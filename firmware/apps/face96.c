#include "soc.h"
#include "ai_mmio.h"
#include "tile_stream.h"
#include "face96_model.h"

#define Q16 65536u
#define CONFIDENCE_Q15 4915u
#define CANDIDATES 567u
#define MAX_DETECTIONS 100u

struct detection { int32_t x1,y1,x2,y2; uint32_t score; };
static struct detection candidates[CANDIDATES];
static uint16_t kept[MAX_DETECTIONS];
static uint8_t logits[2592];
static uint16_t sigmoid[256];
static struct tile_stream stream;

extern char __stack_guard_start[];
int face96_load(unsigned *case_out);

static void hex32(uint32_t value) {
    for (unsigned shift=32; shift; shift-=8) uart_puthex8((value>>(shift-8))&255u);
}

static void field(const char *label, uint32_t value) {
    uart_puts(label);
    uart_put_u32(value);
}

static void fail(const char *label, unsigned error) {
    uart_puts("FACE96_FAIL ");
    uart_puts(label);
    field(" code=",error);
    field(" ordinal=",(uint32_t)stream.ordinal);
    uart_puts(" status=");
    hex32(MMIO32(AI_BASE+AI_R_STATUS));
    uart_puts(" error=");
    hex32(MMIO32(AI_BASE+AI_R_ERROR));
    uart_putc('\n');
    uart_flush();
    GPIO_OUT=3;
    for (;;) {}
}

static int read_ddr(uint32_t address, void *data, uint32_t bytes) {
    uint8_t *out=data;
    for (uint32_t offset=0; offset<bytes; offset+=256u) {
        uint32_t n=bytes-offset;
        if (n>256u) n=256u;
        if (ai_ddr_read(address+offset,out+offset,n)) return 0;
    }
    return 1;
}

static uint32_t sigmoid_at(unsigned index) {
    return sigmoid[logits[index]^128u];
}

static unsigned gather(void) {
    unsigned count=0;
    for (unsigned h=0; h<3; ++h) {
        const struct face96_head *head=&face96_heads[h];
        unsigned size=head->side;
        unsigned bytes=(size*size*18u+15u)&~15u;
        if (!read_ddr(head->address,logits,bytes) || !read_ddr(head->lut,sigmoid,sizeof(sigmoid)))
            fail("head_read",h);
        /* Anchor-major traversal is also the stable tie break used by the reference. */
        for (unsigned anchor=0; anchor<3; ++anchor) {
            for (unsigned y=0; y<size; ++y) for (unsigned x=0; x<size; ++x) {
                unsigned base=(y*size+x)*18u+anchor*6u;
                uint32_t score=(sigmoid_at(base+4)*sigmoid_at(base+5)+16384u)>>15;
                if (score<=CONFIDENCE_Q15) continue;
                int32_t cx=((int32_t)(4u*sigmoid_at(base)+x*Q16)-32768)*(int32_t)head->stride;
                int32_t cy=((int32_t)(4u*sigmoid_at(base+1)+y*Q16)-32768)*(int32_t)head->stride;
                uint32_t sw=sigmoid_at(base+2),sh=sigmoid_at(base+3);
                int32_t w=(int32_t)(((uint64_t)(sw*sw)*head->anchor[anchor][0]+(1u<<27))>>28);
                int32_t ht=(int32_t)(((uint64_t)(sh*sh)*head->anchor[anchor][1]+(1u<<27))>>28);
                struct detection box={cx-w/2,cy-ht/2,cx-w/2+w,cy-ht/2+ht,score};
                unsigned pos=count++;
                while (pos && candidates[pos-1].score<score) {
                    candidates[pos]=candidates[pos-1];
                    --pos;
                }
                candidates[pos]=box;
            }
        }
    }
    return count;
}

static uint32_t distance(int32_t upper,int32_t lower) {
    return upper>lower ? (uint32_t)(upper-lower) : 0;
}

static uint64_t area(const struct detection *b) {
    return (uint64_t)distance(b->x2,b->x1)*distance(b->y2,b->y1);
}

static int suppress(const struct detection *a,const struct detection *b,uint64_t a_area) {
    int32_t right=a->x2<b->x2?a->x2:b->x2, left=a->x1>b->x1?a->x1:b->x1;
    int32_t bottom=a->y2<b->y2?a->y2:b->y2, top=a->y1>b->y1?a->y1:b->y1;
    uint64_t inter=(uint64_t)distance(right,left)*distance(bottom,top);
    return inter*5u > (a_area+area(b)-inter)*3u;
}

static unsigned nms(unsigned count) {
    unsigned survivors=0;
    for (unsigned i=0; i<count && survivors<MAX_DETECTIONS; ++i) {
        uint64_t a_area=area(&candidates[i]);
        unsigned j=0;
        while (j<survivors && !suppress(&candidates[i],&candidates[kept[j]],a_area)) ++j;
        if (j==survivors) kept[survivors++]=(uint16_t)i;
    }
    return survivors;
}

/* Positive numerator, quotient fits in 32 bits. Split the division so the
 * upper word is already reduced before stepping through the low 32 bits. */
static uint32_t rounded_scale(int32_t value,uint32_t offset,uint32_t original,uint32_t resized) {
    int32_t shifted=value-(int32_t)(offset*Q16);
    if (shifted<=0) return 0;
    if ((uint32_t)shifted>=resized*Q16) return original*Q16;
    uint64_t numerator=(uint64_t)(uint32_t)shifted*original+resized/2u;
    uint32_t remainder=(uint32_t)(numerator>>32), low=(uint32_t)numerator, result=0;
    for (unsigned n=32;n;--n) {
        remainder=(remainder<<1)|((low>>(n-1))&1u);
        if (remainder>=resized) {
            remainder-=resized;
            result|=1u<<(n-1);
        }
    }
    return result;
}

static void emit_boxes(unsigned count,const struct face96_case *meta) {
    for (unsigned i=0;i<count;++i) {
        const struct detection *box=&candidates[kept[i]];
        uart_puts("FACE96_BOX");
        field(" idx=",i);
        field(" x1=",rounded_scale(box->x1,meta->left,meta->width,meta->resized_width));
        field(" y1=",rounded_scale(box->y1,meta->top,meta->height,meta->resized_height));
        field(" x2=",rounded_scale(box->x2,meta->left,meta->width,meta->resized_width));
        field(" y2=",rounded_scale(box->y2,meta->top,meta->height,meta->resized_height));
        field(" score=",box->score);
        uart_putc('\n');
    }
}

#define DISPLAY_BASE 0x40006000u
#define DISPLAY_IMAGE 0x0e000000u

static void publish(unsigned count) {
    uint16_t row[96];
    for(unsigned y=0;y<96;++y) {
        if(!read_ddr(DISPLAY_IMAGE+y*sizeof(row),row,sizeof(row))) fail("display_read",y);
        for(unsigned n=0;n<count;++n) {
            const struct detection *box=&candidates[kept[n]];
            unsigned left=rounded_scale(box->x1,0,96,96)>>16;
            unsigned right=rounded_scale(box->x2,0,96,96)>>16;
            unsigned top=rounded_scale(box->y1,0,96,96)>>16;
            unsigned bottom=rounded_scale(box->y2,0,96,96)>>16;
            if(left>=96 || top>=96 || right<=left || bottom<=top) continue;
            if(right>=96) right=95;
            if(bottom>=96) bottom=95;
            if(y<top || y>bottom) continue;
            if(y==top || y==bottom) {
                for(unsigned x=left;x<=right;++x) row[x]=0x07e0;
            } else {
                row[left]=0x07e0;
                row[right]=0x07e0;
            }
        }
        for(unsigned x=0;x<96;x+=2)
            MMIO32(DISPLAY_BASE)=(uint32_t)row[x]|((uint32_t)row[x+1]<<16);
    }
    __asm__ volatile("fence iorw,iorw":::"memory");
    MMIO32(DISPLAY_BASE+4)=1;
    uart_puts("FACE96_DISPLAY_READY width=96 height=96\n");
}

int main(void) {
    uart_init();
    timer_start();
    GPIO_OE=3;
    GPIO_OUT=1;
    volatile uint32_t *guard=(volatile uint32_t *)(void *)__stack_guard_start;
    for (unsigned i=0;i<16;++i) guard[i]=0xc0def00du^i;
    uint64_t start=timer_ticks();
    while (!(MMIO32(0x40004004u)&1u))
        if (timer_ticks()-start>=20ull*SOC_CLOCK_HZ) fail("ddr_ready",0);
    int status=tile_stream_init(&stream);
    if (status) fail("ai_init",(unsigned)status);
    unsigned selected;
    status=face96_load(&selected);
    if (status) fail("loader",(unsigned)status);
    uint32_t header[16];
    const struct face96_profile *profile=&face96_profiles[0];
    if (!read_ddr(FACE96_STREAM,header,sizeof(header))) fail("stream_read",0);
    if (header[3]!=profile->jobs || header[6]!=profile->layers ||
        header[7]!=profile->model_crc || header[8]!=profile->stream_crc ||
        header[10]!=96 || header[11]!=96 || header[12]!=3) fail("stream_identity",0);
    uart_puts("FACE96_BEGIN");
    field(" case=",selected); field(" profile=",0); field(" jobs=",profile->jobs);
    uart_putc('\n');
    start=timer_ticks();
    status=tile_run_ddr(&stream,FACE96_STREAM,profile->jobs,5u*SOC_CLOCK_HZ);
    if (status) fail("scheduler",(unsigned)status);
    if (stream.owned || stream.completed!=profile->jobs || stream.ordinal!=profile->jobs ||
        MMIO32(AI_BASE+AI_R_ACCEPTED)!=profile->jobs ||
        MMIO32(AI_BASE+AI_R_COMPLETED)!=profile->jobs || !stream.cycles) fail("accounting",0);
    unsigned count=nms(gather());
    uint64_t elapsed=timer_ticks()-start;
    for (unsigned i=0;i<16;++i) if (guard[i]!=(0xc0def00du^i)) fail("stack",i);
    static const struct face96_case image={96,96,96,96,0,0};
    emit_boxes(count,&image);
    publish(count);
    uart_puts("FACE96_PASS");
    field(" case=",selected); field(" profile=",0);
    field(" jobs=",stream.completed); field(" boxes=",count);
    uart_puts(" hw_cycles="); hex32((uint32_t)(stream.cycles>>32)); hex32((uint32_t)stream.cycles);
    uart_puts(" total_cycles="); hex32((uint32_t)(elapsed>>32)); hex32((uint32_t)elapsed);
    uart_putc('\n');
    uart_flush();
    GPIO_OUT=2;
    for (;;) {}
}

