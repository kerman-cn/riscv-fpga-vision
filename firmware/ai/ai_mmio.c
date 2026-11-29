#include "ai_mmio.h"
#include "soc.h"
static uint32_t read_reg(void *u,uint32_t r){(void)u;return MMIO32(AI_BASE+r);}
static void write_reg(void *u,uint32_t r,uint32_t v){(void)u;MMIO32(AI_BASE+r)=v;}
static uint64_t now(void *u){(void)u;return timer_ticks();}
static void barrier(void *u){(void)u;__asm__ volatile("fence iorw,iorw":::"memory");}
static void hex(uint32_t x){uart_puthex8(x>>24);uart_puthex8(x>>16);uart_puthex8(x>>8);uart_puthex8(x);}
static void event(void *u,uint32_t kind,uint32_t task,uint32_t tag,uint64_t cycles){
 (void)u;uart_puts("AI_TASK event=");uart_put_u32(kind);uart_puts(" task=");uart_put_u32(task);
 uart_puts(" tag=");hex(tag);uart_puts(" cycles_hi=");hex((uint32_t)(cycles>>32));uart_puts(" cycles_lo=");hex((uint32_t)cycles);uart_putc('\n');
}
struct ai_io ai_mmio_io(void){return (struct ai_io){0,read_reg,write_reg,now,barrier,event};}
#define DDR(r) MMIO32(0x40004000u+(r))
static int transfer(uint32_t address,uint8_t *data,uint32_t bytes,int write){
 if((address&15)||!bytes||(bytes&15)||bytes>256||address>AI_DDR_BYTES-bytes)return AI_E_RANGE;
 if(!(DDR(4)&1))return AI_E_UNREADY;
 if(write)for(uint32_t i=0;i<bytes;i+=4)DDR(256+i)=(uint32_t)data[i]|((uint32_t)data[i+1]<<8)|((uint32_t)data[i+2]<<16)|((uint32_t)data[i+3]<<24);
 DDR(8)=address;DDR(12)=bytes;__asm__ volatile("fence iorw,iorw":::"memory");DDR(16)=write?3:1;
 uint64_t begin=timer_ticks();while(DDR(4)&2)if(timer_ticks()-begin>2ull*SOC_CLOCK_HZ)return AI_E_TIMEOUT;
 if((DDR(4)&(4|8|16))!=4)return AI_E_HW;
 if(!write)for(uint32_t i=0;i<bytes;i+=4){uint32_t v=DDR(256+i);data[i]=(uint8_t)v;data[i+1]=(uint8_t)(v>>8);data[i+2]=(uint8_t)(v>>16);data[i+3]=(uint8_t)(v>>24);}
 return AI_OK;
}
int ai_ddr_read(uint32_t a,void *p,uint32_t n){return transfer(a,p,n,0);}
int ai_ddr_write(uint32_t a,const void *p,uint32_t n){return transfer(a,(uint8_t *)(uintptr_t)p,n,1);}
int ai_ddr_crc(uint32_t address,uint32_t bytes,uint32_t *out){
 uint8_t buffer[256];uint32_t crc=0xffffffffu;
 if(!out || !bytes || (address&15) || bytes>AI_DDR_BYTES || address>AI_DDR_BYTES-bytes)return AI_E_RANGE;
 while(bytes){uint32_t actual=bytes>256?256:bytes,n=(actual+15)&~15u;
  if(address>AI_DDR_BYTES-n)return AI_E_RANGE;
  int e=ai_ddr_read(address,buffer,n);if(e)return e;
  for(uint32_t i=0;i<actual;i++){crc^=buffer[i];for(unsigned j=0;j<8;j++)crc=(crc>>1)^((0u-(crc&1u))&0xedb88320u);}
  address+=n;bytes-=actual;
 }*out=~crc;return AI_OK;
}
