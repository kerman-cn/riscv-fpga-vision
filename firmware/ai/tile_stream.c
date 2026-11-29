#include "tile_stream.h"
#include "ai_mmio.h"
#include "soc.h"
static uint32_t buffer[TILE_WINDOW][32];
static uint32_t rd(uint32_t a){return MMIO32(AI_BASE+a);}
static void wr(uint32_t a,uint32_t v){MMIO32(AI_BASE+a)=v;__asm__ volatile("fence iorw,iorw":::"memory");}
static int failure(struct tile_stream*s,int e){if(!s->poisoned){s->first_error=(uint32_t)e;s->first_ordinal=s->ordinal;s->first_tag=s->current_tag;s->first_status=rd(AI_R_STATUS);s->first_hw_error=rd(AI_R_ERROR);}s->poisoned=1;s->active=0;return e;}
int tile_stream_init(struct tile_stream*s){
 if(!s)return TILE_E_STATE;
 *s=(struct tile_stream){0};
 if(rd(AI_R_ID)!=AI_ID)return TILE_E_ID;
 if(rd(AI_R_ABI)!=AI_ABI||rd(AI_R_OPS)!=0x3fffu||(rd(AI_R_CAPS)&0x800003ffu)!=0x3ffu||rd(64)!=4096||rd(68)!=32||rd(76)!=0)return TILE_E_ABI;
 if(rd(AI_R_STATUS)!=33||rd(AI_R_ACCEPTED)||rd(AI_R_COMPLETED))return TILE_E_STATE;
 s->initialized=1;s->next_tag=1;return TILE_OK;
}
static uint32_t crc_update(uint32_t crc,const void*ptr,uint32_t bytes){const uint8_t*p=ptr;for(uint32_t i=0;i<bytes;i++){crc^=p[i];for(unsigned b=0;b<8;b++)crc=(crc>>1)^((0u-(crc&1u))&0xedb88320u);}return crc;}
static int fetch(uint32_t address,uint32_t bytes){
 uint8_t*p=(uint8_t*)buffer;
 for(uint32_t pos=0;pos<bytes;){uint32_t n=bytes-pos;if(n>256)n=256;if(ai_ddr_read(address+pos,p+pos,n))return TILE_E_IO;pos+=n;}return TILE_OK;
}
static int window_run(struct tile_stream*s,unsigned n,uint32_t timeout){
 if(rd(AI_R_STATUS)!=33)return failure(s,TILE_E_STATE);
 wr(AI_R_CMD,AI_C_CLAIM);uint32_t status=rd(AI_R_STATUS);if(!(status&AI_S_OWNED))return failure(s,TILE_E_LEASE);s->owned=1;
 for(unsigned i=0;i<n;i++){
  if(!s->next_tag)return failure(s,TILE_E_TAG);
  wr(AI_R_CMD,AI_C_CLEAR);status=rd(AI_R_STATUS);if(status!=49)return failure(s,TILE_E_STATE);
  uint32_t accepted=rd(AI_R_ACCEPTED),completed=rd(AI_R_COMPLETED),tag=s->next_tag++;s->current_tag=tag;
  for(unsigned k=0;k<32;k++){wr(AI_R_DESC+4*k,buffer[i][k]);}wr(AI_R_TAG,tag);
  uint64_t begin=timer_ticks();wr(AI_R_CMD,AI_C_START);
  for(;;){status=rd(AI_R_STATUS);if(status&(AI_S_ERROR|AI_S_FAULT))return failure(s,TILE_E_HW);
   if(!(status&AI_S_OWNED)||!(status&AI_S_READY))return failure(s,TILE_E_STATE);
   if(status&AI_S_DONE){if(status!=53||rd(AI_R_DONE_TAG)!=tag||rd(AI_R_ACCEPTED)!=accepted+1u||rd(AI_R_COMPLETED)!=completed+1u)return failure(s,TILE_E_TAG);s->cycles+=((uint64_t)rd(AI_R_CYC_HI)<<32)|rd(AI_R_CYC_LO);s->completed++;s->ordinal++;break;}
   if(timer_ticks()-begin>=timeout)return failure(s,TILE_E_TIMEOUT);
  }
 }
 wr(AI_R_CMD,AI_C_CLEAR);if(rd(AI_R_STATUS)!=49)return failure(s,TILE_E_STATE);wr(AI_R_CMD,AI_C_RELEASE);if(rd(AI_R_STATUS)!=33)return failure(s,TILE_E_STATE);s->owned=0;return TILE_OK;
}
int tile_run_ddr(struct tile_stream*s,uint32_t address,uint32_t max_jobs,uint32_t timeout){
 uint32_t header[16];if(!s||!s->initialized)return TILE_E_STATE;if(s->poisoned)return TILE_E_LOCKED;if(s->active||s->owned||!timeout||timeout>0x7fffffffu)return failure(s,TILE_E_STATE);
 if(address<0x03f00000u||address>0x03ffffc0u||(address&15u)||ai_ddr_read(address,header,64))return failure(s,TILE_E_IO);
 uint32_t count=header[3],bytes=header[9];
 if(header[0]!=TILE_MAGIC||header[1]!=AI_ABI||header[2]||header[4]!=32||header[5]!=128||header[13]||header[14]||ai_crc32(header,60)!=header[15]||!count||count>max_jobs||count>(0x04000000u-address-64)/128||bytes!=64+count*128)return failure(s,TILE_E_HEADER);
 s->active=1;s->ordinal=0;s->completed=0;s->cycles=0;s->current_tag=0;++s->frame;uint32_t crc=0xffffffffu;
 /* Pass1 validates the entire immutable DDR stream before acquiring any lease. */
 for(uint32_t pos=0;pos<count;){unsigned n=count-pos;if(n>32)n=32;int e=fetch(address+64+pos*128,n*128);if(e)return failure(s,e);
  /* Exclude each record's own CRC: CRC(payload || CRC(payload)) has fixed residue. */
  for(unsigned i=0;i<n;i++){if(tile_desc_validate(buffer[i],i))return failure(s,TILE_E_DESC);crc=crc_update(crc,buffer[i],124);}
  pos+=n;
 }
 if((~crc)!=header[8])return failure(s,TILE_E_CRC);
 /* Release between windows: CPU must not steal the DDR mailbox to fetch jobs. */
 for(uint32_t pos=0;pos<count;){unsigned n=count-pos;if(n>32)n=32;int e=fetch(address+64+pos*128,n*128);if(e)return failure(s,e);
  for(unsigned i=0;i<n;i++)if(tile_desc_validate(buffer[i],i))return failure(s,TILE_E_DESC);
  e=window_run(s,n,timeout);if(e)return e;pos+=n;
 }
 if(s->ordinal!=count)return failure(s,TILE_E_ORDER);
 s->active=0;return TILE_OK;
}
