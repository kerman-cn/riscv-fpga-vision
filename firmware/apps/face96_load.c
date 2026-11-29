#include "soc.h"
#include "ai_mmio.h"
#include "face96_load.h"

/* Stop-and-wait receiver. A truncated frame requires reset so an arbitrary
 * payload byte can never be reinterpreted as a command. */
#define BLOCK 256u
static uint8_t payload[BLOCK], readback[BLOCK];

static uint32_t crc_update(uint32_t crc, const uint8_t *data, unsigned count) {
    for (unsigned i=0; i<count; ++i) {
        crc^=data[i];
        for (unsigned j=0; j<8; ++j)
            crc=(crc>>1)^((0u-(crc&1u))&0xedb88320u);
    }
    return crc;
}

static int receive(uint8_t *data, unsigned count) {
    for (unsigned i=0; i<count; ++i)
        if (!uart_getc_timeout(&data[i],SOC_CLOCK_HZ)) return 0;
    return !(UART_STATUS&(UART_OVERRUN|UART_FRAME_ERROR));
}

static void ack(const char *label, unsigned n) {
    uart_puts(label);
    uart_put_u32(n);
    uart_putc('\n');
}

static uint32_t read_u32(const uint8_t *p) {
    return (uint32_t)p[0]|((uint32_t)p[1]<<8)|((uint32_t)p[2]<<16)|((uint32_t)p[3]<<24);
}

int face96_load(unsigned *case_out) {
    unsigned selected=2, region=0, offset=0, block=0;
    uint32_t rolling=UINT32_MAX, image_crc=0, display_crc=0;
    uart_puts("FACE96_LOAD_READY v=2\n");
    for (;;) {
        uint8_t cmd;
        if (!uart_getc_timeout(&cmd,SOC_CLOCK_HZ)) continue;
        if (UART_STATUS&(UART_OVERRUN|UART_FRAME_ERROR)) return 1;
        if (cmd=='?') {
            uart_puts("FACE96_LOAD_READY v=2\n");
        } else if (cmd=='b') {
            uint8_t metadata[8];
            if (!receive(metadata,sizeof(metadata))) return 1;
            image_crc=read_u32(metadata);
            display_crc=read_u32(metadata+4);
            selected=0;
            region=offset=block=0;
            rolling=UINT32_MAX;
            ack("FACE96_LOAD_BEGIN ",selected);
        } else if (cmd=='g') {
            if (selected>=2 || region!=4u) {
                uart_puts("FACE96_LOAD_REJECT incomplete\n");
                continue;
            }
            *case_out=selected;
            uart_puts("FACE96_LOAD_VERIFIED\n");
            return 0;
        } else if (cmd=='w') {
            if (selected>=2 || region>=4u) return 2;
            struct face96_region current=region<3u?face96_regions[0][region]:
                (struct face96_region){0x0e000000u,18432u,display_crc};
            if(region==2u) current.crc=image_crc;
            const struct face96_region *r=&current;
            unsigned n=r->bytes-offset;
            if (n>BLOCK) n=BLOCK;
            uint8_t header[12];
            if (!receive(header,sizeof(header))) return 1;
            if (read_u32(header)!=block || read_u32(header+4)!=n) return 5;
            if (!receive(payload,n)) return 1;
            uint32_t want=read_u32(header+8);
            if ((~crc_update(UINT32_MAX,payload,n))!=want) {
                ack("FACE96_LOAD_BADCRC ",block);
                continue;
            }
            uint32_t addr=r->address+offset;
            if (ai_ddr_write(addr,payload,n) || ai_ddr_read(addr,readback,n) ||
                memcmp(payload,readback,n)) return 3;
            rolling=crc_update(rolling,readback,n);
            offset+=n;
            if (offset==r->bytes) {
                if ((~rolling)!=r->crc) return 4;
                ++region;
                offset=0;
                rolling=UINT32_MAX;
            }
            ack("FACE96_LOAD_ACK ",block++);
        } else {
            uart_puts("FACE96_LOAD_REJECT command\n");
        }
    }
}
