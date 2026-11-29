#ifndef AI_DEMO_H
#define AI_DEMO_H
#include "ai_mmio.h"
#include "ai_demo_model.h"
static inline int ai_demo_verify(struct ai_graph *graph){
 *graph=ai_demo_graph;
 for(unsigned i=0;i<AI_DEMO_ASSETS;i++){
  uint32_t crc;const struct ai_asset *a=&ai_demo_assets[i];int e=ai_ddr_crc(a->address,a->bytes,&crc);
  if(e)return e;
  if(crc!=a->crc)return AI_E_INPUT;
  graph->loaded[a->tensor/32]|=1u<<(a->tensor&31);
 }return AI_OK;
}
#endif
