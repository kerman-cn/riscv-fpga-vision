#ifndef AI_SCHED_H
#define AI_SCHED_H
#include <stdint.h>
#define AI_MAX_TASKS 128u
#define AI_MAX_TENSORS 256u
#define AI_DEP_WORDS 4u
#define AI_LOADED_WORDS 8u
#define AI_NONE 0xffffffffu
#define AI_ID 0x41495333u
#define AI_ABI 0x00030000u
#define AI_BASE 0x40005000u
#define AI_DDR_BYTES 0x20000000u
#define AI_DESC_WORDS 32u
#define AI_EXTERNAL 1u
#define AI_FINAL 2u
#define AI_FMT_I8 1u
#define AI_FMT_I32 2u
#define AI_FMT_QCH 3u
#define AI_FMT_LUT_I8 4u /* exactly 256 bytes, indexed by signed_input + 128 */
enum ai_op { AI_CONV=0,AI_POOL=1,AI_ADD=2,AI_CONCAT=3,AI_UPSAMPLE=4,AI_REQUANT=5,AI_LUT_I8=6,AI_CONV_LUT=7,AI_OPS=8 };
#define AI_OP_MASK ((1u<<AI_OPS)-1u)
enum ai_error { AI_OK=0,AI_E_GRAPH=1,AI_E_RANGE=2,AI_E_SHAPE=3,AI_E_OP=4,
 AI_E_DEP=5,AI_E_LIFETIME=6,AI_E_QUANT=7,AI_E_ID=8,AI_E_ABI=9,
 AI_E_UNREADY=10,AI_E_LEASE=11,AI_E_TIMEOUT=12,AI_E_HW=13,AI_E_TAG=14,
 AI_E_ACCEPT=15,AI_E_STATE=16,AI_E_LOCKED=17,AI_E_INPUT=18,AI_E_MODEL=19 };
enum ai_reg { AI_R_ID=0,AI_R_ABI=4,AI_R_OPS=8,AI_R_STATUS=12,AI_R_CMD=16,
 AI_R_TAG=20,AI_R_DONE_TAG=24,AI_R_ERROR=28,AI_R_CYC_LO=32,AI_R_CYC_HI=36,
 AI_R_CAPS=40,AI_R_ACCEPTED=44,AI_R_COMPLETED=48,AI_R_MAX_DIM=52,
 AI_R_MAX_CHANNELS=56,AI_R_MAX_KERNEL=60,AI_R_DESC=256 };
#define AI_S_READY 1u
#define AI_S_BUSY 2u
#define AI_S_DONE 4u
#define AI_S_ERROR 8u
#define AI_S_OWNED 16u
#define AI_S_QUIET 32u
#define AI_S_FAULT 64u
#define AI_C_START 1u
#define AI_C_CLEAR 2u
#define AI_C_CLAIM 4u
#define AI_C_RELEASE 8u
#define AI_CAP_SIM 0x80000000u
#define AI_CAP_REQUIRED 1023u /* ABI3 adds gather/weights/raw64/finalize/masked scatter */

struct ai_tensor { uint32_t address,bytes,h,w,c,format,quant_id,flags; };
/* in1 is an image for ADD/CONCAT, a 256-byte LUT for LUT_I8/CONV_LUT.
   CONV_LUT saturates the QCH result to INT8 BEFORE indexing the LUT. */
struct ai_task { uint32_t op,in0,in1,weights,bias,quant,out,kx,ky,sx,sy,pl,pr,pt,pb; };
struct ai_graph {
 const struct ai_tensor *tensors;const struct ai_task *tasks;
 uint32_t tensor_count,task_count,arena_begin,arena_end;
 uint32_t loaded[AI_LOADED_WORDS]; /* Caller attests external tensors were loaded/verified. */
};
struct ai_plan { uint32_t order[AI_MAX_TASKS],deps[AI_MAX_TASKS][AI_DEP_WORDS],count; };
struct ai_io {
 void *user;
 uint32_t (*read)(void *,uint32_t);
 void (*write)(void *,uint32_t,uint32_t);
 uint64_t (*now)(void *);
 void (*fence)(void *);
 void (*event)(void *,uint32_t,uint32_t,uint32_t,uint64_t); /* event,logical-task,tag,cycles */
};
struct ai_driver {
 struct ai_io io;uint32_t initialized,poisoned,next_tag,op_mask,max_dim,max_channels,max_kernel,simulated;
 uint32_t last_task,last_tag,last_status,last_hw_error,completed;
 uint64_t last_hw_cycles,last_wait_ticks;
};
enum ai_event { AI_EVENT_START=1,AI_EVENT_DONE=2,AI_EVENT_FAIL=3 };
int ai_validate(const struct ai_graph *,struct ai_plan *);
int ai_open(struct ai_driver *,const struct ai_io *);
int ai_run(struct ai_driver *,const struct ai_graph *,uint32_t timeout_ticks);
uint32_t ai_crc32(const void *,uint32_t);
const char *ai_error_name(int);
#endif
