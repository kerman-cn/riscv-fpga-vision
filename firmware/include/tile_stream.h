#ifndef TILE_STREAM_H
#define TILE_STREAM_H
#include "ai_sched.h"
#define TILE_WINDOW 32u
#define TILE_MAGIC 0x334c4954u
#define TILE_PACK 8u
#define TILE_SCATTER 9u
#define TILE_WEIGHTS 10u
#define TILE_MAC_INIT 11u
#define TILE_MAC_ADD 12u
#define TILE_FINALIZE 13u
enum tile_error { TILE_OK=0,TILE_E_ID=1,TILE_E_ABI=2,TILE_E_HEADER=3,TILE_E_CRC=4,TILE_E_DESC=5,TILE_E_STATE=6,TILE_E_LEASE=7,TILE_E_TIMEOUT=8,TILE_E_HW=9,TILE_E_TAG=10,TILE_E_ORDER=11,TILE_E_LOCKED=12,TILE_E_IO=13 };
struct tile_stream {
 uint32_t initialized,poisoned,active,owned,next_tag,current_tag,frame,completed;
 uint64_t ordinal,first_ordinal;
 uint32_t first_error,first_tag,first_status,first_hw_error;
 uint64_t cycles;
};
int tile_desc_validate(const uint32_t d[32],uint32_t slot);
int tile_stream_init(struct tile_stream *s);
int tile_run_ddr(struct tile_stream *s,uint32_t stream_address,uint32_t max_jobs,uint32_t timeout_ticks);
#endif
