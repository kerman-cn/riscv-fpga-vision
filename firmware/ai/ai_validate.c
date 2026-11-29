#include "ai_sched.h"
static int mul(uint32_t a,uint32_t b,uint32_t *out){if(b && a>0xffffffffu/b)return 0;*out=a*b;return 1;}
static int product3(uint32_t a,uint32_t b,uint32_t c,uint32_t *n){return mul(a,b,n)&&mul(*n,c,n);}
static int image(const struct ai_tensor *t){uint32_t n;return t->format==AI_FMT_I8 && t->h && t->w && t->c && t->h<=4096 && t->w<=4096 && t->c<=4096 && product3(t->h,t->w,t->c,&n) && n==t->bytes;}
static uint32_t inputs(const struct ai_task *t,uint32_t ids[5]){
 uint32_t n=0;ids[n++]=t->in0;
 if(t->op==AI_CONV || t->op==AI_CONV_LUT){ids[n++]=t->weights;ids[n++]=t->bias;ids[n++]=t->quant;}
 if(t->op==AI_REQUANT)ids[n++]=t->quant;
 if(t->op==AI_ADD || t->op==AI_CONCAT || t->op==AI_LUT_I8 || t->op==AI_CONV_LUT)ids[n++]=t->in1;
 return n;
}
static int geometry(uint32_t in,uint32_t k,uint32_t s,uint32_t before,uint32_t after,uint32_t out){
 if(!k || k>7 || !s || s>2 || before>7 || after>7 || in>0xffffffffu-before-after)return 0;
 uint32_t padded=in+before+after;return padded>=k && (padded-k)/s+1==out;
}
int ai_validate(const struct ai_graph *g,struct ai_plan *p){
 /* Single-threaded bare-metal API; not callable recursively or from an ISR.
    Workspace is static to preserve the platform's 4KiB stack. */
 static int producer[AI_MAX_TENSORS];
 static uint32_t birth[AI_MAX_TENSORS],death[AI_MAX_TENSORS],step[AI_MAX_TASKS];
 uint32_t ids[5],seen[AI_DEP_WORDS]={0};
 if(!g || !p || !g->tasks || !g->tensors || !g->task_count || g->task_count>AI_MAX_TASKS || !g->tensor_count || g->tensor_count>AI_MAX_TENSORS)return AI_E_GRAPH;
 if((g->arena_begin&15u)||(g->arena_end&15u)||g->arena_begin>=g->arena_end||g->arena_end>AI_DDR_BYTES)return AI_E_RANGE;
 p->count=0;
 for(uint32_t i=0;i<g->tensor_count;i++){
  const struct ai_tensor *t=&g->tensors[i];uint32_t bytes;
  if(!t->bytes || t->bytes>0xfffffff0u || (t->address&15u))return AI_E_RANGE;
  bytes=(t->bytes+15u)&~15u;
  if(t->address<g->arena_begin || t->address>=g->arena_end || bytes>g->arena_end-t->address || t->flags&~(AI_EXTERNAL|AI_FINAL))return AI_E_RANGE;
  if(t->format!=AI_FMT_I8 && t->format!=AI_FMT_I32 && t->format!=AI_FMT_QCH && t->format!=AI_FMT_LUT_I8)return AI_E_SHAPE;
  if(t->flags&AI_EXTERNAL){if(!(g->loaded[i/32]&(1u<<(i&31))))return AI_E_INPUT;}
  producer[i]=-1;birth[i]=0;death[i]=0;
 }
 for(uint32_t i=0;i<g->task_count;i++){
  const struct ai_task *t=&g->tasks[i];
  if(t->op>=AI_OPS)return AI_E_OP;
  if(t->out>=g->tensor_count || producer[t->out]!=-1 || (g->tensors[t->out].flags&AI_EXTERNAL))return AI_E_DEP;
  producer[t->out]=(int)i;
  uint32_t n=inputs(t,ids);for(uint32_t k=0;k<n;k++)if(ids[k]>=g->tensor_count)return AI_E_DEP;
  unsigned conv=t->op==AI_CONV||t->op==AI_CONV_LUT;
  if(!conv && (t->weights!=AI_NONE||t->bias!=AI_NONE))return AI_E_GRAPH;
  if(!conv && t->op!=AI_REQUANT && t->quant!=AI_NONE)return AI_E_GRAPH;
  if(t->op!=AI_ADD && t->op!=AI_CONCAT && t->op!=AI_LUT_I8 && t->op!=AI_CONV_LUT && t->in1!=AI_NONE)return AI_E_GRAPH;
  const struct ai_tensor *a=&g->tensors[t->in0],*o=&g->tensors[t->out];
  if(!image(a)||!image(o))return AI_E_SHAPE;
  if(conv || t->op==AI_POOL){
   if(!geometry(a->w,t->kx,t->sx,t->pl,t->pr,o->w)||!geometry(a->h,t->ky,t->sy,t->pt,t->pb,o->h))return AI_E_SHAPE;
  } else if(t->kx!=1 || t->ky!=1 || t->pl || t->pr || t->pt || t->pb)return AI_E_SHAPE;
  if(conv){
   const struct ai_tensor *w=&g->tensors[t->weights],*b=&g->tensors[t->bias],*q=&g->tensors[t->quant];uint32_t n;
   if(!product3(t->kx,t->ky,a->c,&n)||!mul(n,o->c,&n)||w->format!=AI_FMT_I8||w->bytes!=n)return AI_E_SHAPE;
   if(!mul(o->c,4,&n)||b->format!=AI_FMT_I32||b->bytes!=n)return AI_E_SHAPE;
   if(!mul(o->c,16,&n)||q->format!=AI_FMT_QCH||q->bytes!=n)return AI_E_QUANT;
  }
  if(t->op==AI_LUT_I8 || t->op==AI_CONV_LUT){
   const struct ai_tensor *lut=&g->tensors[t->in1];
   if(lut->format!=AI_FMT_LUT_I8||lut->bytes!=256||lut->quant_id!=o->quant_id)return AI_E_QUANT;
  }
  if(t->op==AI_REQUANT || t->op==AI_LUT_I8){
   if(a->h!=o->h||a->w!=o->w||a->c!=o->c||t->sx!=1||t->sy!=1)return AI_E_SHAPE;
   if(t->op==AI_REQUANT){const struct ai_tensor *q=&g->tensors[t->quant];if(q->format!=AI_FMT_QCH||q->bytes!=16||q->quant_id!=o->quant_id)return AI_E_QUANT;}
  }
  if(!conv && t->op!=AI_REQUANT && t->op!=AI_LUT_I8){
   if(a->quant_id!=o->quant_id)return AI_E_QUANT;
   if(t->op==AI_POOL && a->c!=o->c)return AI_E_SHAPE;
   if(t->op==AI_ADD || t->op==AI_CONCAT){
    const struct ai_tensor *b=&g->tensors[t->in1];
    if(!image(b)||a->h!=b->h||a->w!=b->w||o->h!=a->h||o->w!=a->w||t->sx!=1||t->sy!=1)return AI_E_SHAPE;
    if(b->quant_id!=o->quant_id)return AI_E_QUANT;
    if(t->op==AI_ADD ? (a->c!=b->c||o->c!=a->c) : (a->c>0xffffffffu-b->c||o->c!=a->c+b->c))return AI_E_SHAPE;
   }
   if(t->op==AI_UPSAMPLE && (t->sx!=2||t->sy!=2||o->h!=a->h*2||o->w!=a->w*2||o->c!=a->c))return AI_E_SHAPE;
  }
 }
 for(uint32_t i=0;i<g->tensor_count;i++)if(producer[i]<0 && !(g->tensors[i].flags&AI_EXTERNAL))return AI_E_DEP;
 for(uint32_t i=0;i<g->task_count;i++){
  uint32_t n=inputs(&g->tasks[i],ids);
  for(unsigned w=0;w<AI_DEP_WORDS;w++)p->deps[i][w]=0;
  for(uint32_t k=0;k<n;k++)if(producer[ids[k]]>=0){unsigned src=(unsigned)producer[ids[k]];p->deps[i][src/32]|=1u<<(src&31);}
 }
 while(p->count<g->task_count){
  uint32_t old=p->count;
  for(uint32_t i=0;i<g->task_count;i++)if(!(seen[i/32]&(1u<<(i&31)))){
   unsigned ready=1;for(unsigned w=0;w<AI_DEP_WORDS;w++)if(p->deps[i][w]&~seen[w])ready=0;
   if(!ready)continue;
   step[i]=p->count;p->order[p->count++]=i;seen[i/32]|=1u<<(i&31);break;
  }
  if(old==p->count)return AI_E_DEP;
 }
 for(uint32_t i=0;i<g->tensor_count;i++){
  birth[i]=producer[i]<0?0:step[producer[i]];death[i]=birth[i];
  if(g->tensors[i].flags&AI_FINAL)death[i]=g->task_count;
 }
 for(uint32_t i=0;i<g->task_count;i++){
  uint32_t n=inputs(&g->tasks[i],ids);for(uint32_t k=0;k<n;k++)if(death[ids[k]]<step[i])death[ids[k]]=step[i];
 }
 for(uint32_t i=0;i<g->tensor_count;i++)for(uint32_t j=0;j<i;j++){
  const struct ai_tensor *a=&g->tensors[i],*b=&g->tensors[j];
  uint32_t ae=a->address+((a->bytes+15)&~15u),be=b->address+((b->bytes+15)&~15u);
  if(a->address<be && b->address<ae && birth[i]<=death[j] && birth[j]<=death[i])return AI_E_LIFETIME;
 }
 return AI_OK;
}
uint32_t ai_crc32(const void *data,uint32_t count){const uint8_t *p=data;uint32_t crc=0xffffffffu;
 for(uint32_t i=0;i<count;i++){crc^=p[i];for(unsigned j=0;j<8;j++)crc=(crc>>1)^((0u-(crc&1u))&0xedb88320u);}return ~crc;
}
const char *ai_error_name(int e){static const char *const names[]={"OK","GRAPH","RANGE","SHAPE","OP","DEP","LIFETIME","QUANT","ID","ABI","UNREADY","LEASE","TIMEOUT","HW","TAG","ACCEPT","STATE","LOCKED","INPUT","MODEL"};return (unsigned)e<sizeof(names)/sizeof(names[0])?names[e]:"UNKNOWN";}
