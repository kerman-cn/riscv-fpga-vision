#include "ai_sched.h"
static uint32_t rd(struct ai_driver *d,uint32_t a){return d->io.read(d->io.user,a);}
static void wr(struct ai_driver *d,uint32_t a,uint32_t v){d->io.write(d->io.user,a,v);}
static void barrier(struct ai_driver *d){d->io.fence(d->io.user);}
static void event(struct ai_driver *d,uint32_t type,uint64_t cycles){if(d->io.event)d->io.event(d->io.user,type,d->last_task,d->last_tag,cycles);}
static int fail(struct ai_driver *d,int e,int poison){d->last_status=rd(d,AI_R_STATUS);d->last_hw_error=rd(d,AI_R_ERROR);if(poison)d->poisoned=1;event(d,AI_EVENT_FAIL,0);return e;}
int ai_open(struct ai_driver *d,const struct ai_io *io){
 if(!d||!io||!io->read||!io->write||!io->now||!io->fence)return AI_E_GRAPH;
 /* Call once after common reset, never as a recovery for an in-flight operation. */
 *d=(struct ai_driver){0};d->io=*io;d->next_tag=1;
 if(rd(d,AI_R_ID)!=AI_ID)return AI_E_ID;
 if(rd(d,AI_R_ABI)!=AI_ABI)return AI_E_ABI;
 uint32_t caps=rd(d,AI_R_CAPS);if((caps&AI_CAP_REQUIRED)!=AI_CAP_REQUIRED)return AI_E_ABI;
 d->simulated=!!(caps&AI_CAP_SIM);d->op_mask=rd(d,AI_R_OPS);
 d->max_dim=rd(d,AI_R_MAX_DIM);d->max_channels=rd(d,AI_R_MAX_CHANNELS);d->max_kernel=rd(d,AI_R_MAX_KERNEL);
 if(!d->max_dim||!d->max_channels||!d->max_kernel)return AI_E_ABI;
 d->last_status=rd(d,AI_R_STATUS);
 if((d->last_status&(AI_S_READY|AI_S_QUIET|AI_S_BUSY|AI_S_OWNED|AI_S_FAULT))!=(AI_S_READY|AI_S_QUIET))return AI_E_UNREADY;
 d->initialized=1;return AI_OK;
}
static uint32_t address(const struct ai_graph *g,uint32_t id){return id==AI_NONE?0:g->tensors[id].address;}
static void descriptor(const struct ai_graph *g,uint32_t i,uint32_t words[AI_DESC_WORDS]){
 const struct ai_task *t=&g->tasks[i];const struct ai_tensor *a=&g->tensors[t->in0],*o=&g->tensors[t->out];
 for(unsigned k=0;k<AI_DESC_WORDS;k++)words[k]=0;
 words[0]=AI_ABI;words[1]=i;words[2]=t->op;words[3]=address(g,t->in0);words[4]=address(g,t->in1);
 words[5]=address(g,t->weights);words[6]=address(g,t->bias);words[7]=address(g,t->quant);words[8]=address(g,t->out);
 words[9]=a->h;words[10]=a->w;words[11]=a->c;words[12]=o->h;words[13]=o->w;words[14]=o->c;
 words[15]=t->kx;words[16]=t->ky;words[17]=t->sx;words[18]=t->sy;words[19]=t->pl;words[20]=t->pr;words[21]=t->pt;words[22]=t->pb;
 words[23]=a->bytes;words[24]=o->bytes;words[25]=a->quant_id;words[26]=o->quant_id;
 if(t->op==AI_ADD || t->op==AI_CONCAT)words[27]=g->tensors[t->in1].c;
 words[31]=ai_crc32(words,31*4);
}
int ai_run(struct ai_driver *d,const struct ai_graph *g,uint32_t timeout_ticks){
 struct ai_plan plan;uint32_t desc[AI_DESC_WORDS];int result;
 if(!d || !d->initialized)return AI_E_UNREADY;
 if(d->poisoned)return AI_E_LOCKED;
 if(!timeout_ticks || timeout_ticks>0x7fffffffu)return AI_E_GRAPH;
 result=ai_validate(g,&plan);if(result)return result;
 /* Validate the complete run before acquiring DDR or programming any task. */
 for(uint32_t i=0;i<g->task_count;i++){
  const struct ai_task *t=&g->tasks[i];const struct ai_tensor *a=&g->tensors[t->in0],*o=&g->tensors[t->out];
  if(!(d->op_mask&(1u<<t->op)))return AI_E_OP;
  if(a->h>d->max_dim||a->w>d->max_dim||o->h>d->max_dim||o->w>d->max_dim||a->c>d->max_channels||o->c>d->max_channels||t->kx>d->max_kernel||t->ky>d->max_kernel)return AI_E_SHAPE;
 }
 uint32_t status=rd(d,AI_R_STATUS);
 if((status&(AI_S_READY|AI_S_QUIET|AI_S_BUSY|AI_S_OWNED|AI_S_FAULT))!=(AI_S_READY|AI_S_QUIET))return AI_E_UNREADY;
 wr(d,AI_R_CMD,AI_C_CLAIM);barrier(d);status=rd(d,AI_R_STATUS);
 /* CLAIM is an atomic try-lock: rejection leaves no pending ownership request. */
 if(!(status&AI_S_OWNED))return AI_E_LEASE;
 if((status&(AI_S_QUIET|AI_S_BUSY|AI_S_FAULT))!=AI_S_QUIET)return fail(d,AI_E_STATE,1);
 d->completed=0;
 for(uint32_t s=0;s<plan.count;s++){
  uint32_t i=plan.order[s];d->last_task=i;
  if(!d->next_tag)return fail(d,AI_E_TAG,1); /* Do not reuse tags after wrap. */
  d->last_tag=d->next_tag++;
  wr(d,AI_R_CMD,AI_C_CLEAR);barrier(d);
  status=rd(d,AI_R_STATUS);
  if((status&(AI_S_OWNED|AI_S_QUIET|AI_S_BUSY|AI_S_DONE|AI_S_ERROR|AI_S_FAULT))!=(AI_S_OWNED|AI_S_QUIET))return fail(d,AI_E_STATE,1);
  uint32_t accepted=rd(d,AI_R_ACCEPTED),completed=rd(d,AI_R_COMPLETED);
  descriptor(g,i,desc);
  for(uint32_t k=0;k<AI_DESC_WORDS;k++)wr(d,AI_R_DESC+k*4,desc[k]);
  wr(d,AI_R_TAG,d->last_tag);barrier(d);
  uint64_t begin=d->io.now(d->io.user);wr(d,AI_R_CMD,AI_C_START);barrier(d);event(d,AI_EVENT_START,0);
  for(;;){
   status=rd(d,AI_R_STATUS);
   if((status&AI_S_ERROR)||(status&AI_S_FAULT))return fail(d,AI_E_HW,1);
   if(!(status&AI_S_OWNED)||!(status&AI_S_READY))return fail(d,AI_E_STATE,1);
   if(status&AI_S_DONE){
    barrier(d);
    if((status&(AI_S_QUIET|AI_S_BUSY))!=AI_S_QUIET)return fail(d,AI_E_STATE,1);
    if(rd(d,AI_R_DONE_TAG)!=d->last_tag)return fail(d,AI_E_TAG,1);
    if(rd(d,AI_R_ACCEPTED)!=accepted+1u||rd(d,AI_R_COMPLETED)!=completed+1u)return fail(d,AI_E_ACCEPT,1);
    uint32_t hi=0,lo=0,hi2=1,retries=0;
    do{hi=rd(d,AI_R_CYC_HI);lo=rd(d,AI_R_CYC_LO);hi2=rd(d,AI_R_CYC_HI);retries++;}while(hi!=hi2&&retries<4);
    if(hi!=hi2)return fail(d,AI_E_STATE,1);
    d->last_hw_cycles=((uint64_t)hi<<32)|lo;d->last_wait_ticks=d->io.now(d->io.user)-begin;
    d->completed++;event(d,AI_EVENT_DONE,d->last_hw_cycles);break;
   }
   if(d->io.now(d->io.user)-begin>=timeout_ticks)return fail(d,AI_E_TIMEOUT,1);
  }
 }
 wr(d,AI_R_CMD,AI_C_CLEAR);barrier(d);
 status=rd(d,AI_R_STATUS);
 if((status&(AI_S_QUIET|AI_S_BUSY|AI_S_FAULT|AI_S_ERROR|AI_S_DONE))!=AI_S_QUIET)return fail(d,AI_E_STATE,1);
 wr(d,AI_R_CMD,AI_C_RELEASE);barrier(d);status=rd(d,AI_R_STATUS);
 if((status&(AI_S_OWNED|AI_S_BUSY|AI_S_FAULT)) || !(status&AI_S_QUIET))return fail(d,AI_E_STATE,1);
 return AI_OK;
}
