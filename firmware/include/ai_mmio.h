#ifndef AI_MMIO_H
#define AI_MMIO_H
#include "ai_sched.h"
struct ai_io ai_mmio_io(void);
int ai_ddr_read(uint32_t address,void *data,uint32_t bytes);
int ai_ddr_write(uint32_t address,const void *data,uint32_t bytes);
int ai_ddr_crc(uint32_t address,uint32_t bytes,uint32_t *crc);
#endif
