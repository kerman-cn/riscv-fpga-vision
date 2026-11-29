#define _POSIX_C_SOURCE 200809L
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#ifndef _WIN32
#include <fcntl.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>
#endif

enum { FRAME_BYTES=96*96*2, TRANSFER_BYTES=FRAME_BYTES+16 };
static uint32_t read_le32(const uint8_t *p) {
    return (uint32_t)p[0]|((uint32_t)p[1]<<8)|((uint32_t)p[2]<<16)|((uint32_t)p[3]<<24);
}
static int valid_trailer(uint32_t magic,uint32_t id,uint32_t size,uint32_t inverse) {
    return magic==0x31444956 && id==1 && size==FRAME_BYTES && inverse==~id;
}
static int save_frame(const char *path,const void *buffer) {
    FILE *output=fopen(path,"wb");
    if(!output) { perror(path); return 0; }
    int ok=fwrite(buffer,1,FRAME_BYTES,output)==FRAME_BYTES;
    if(fclose(output)) ok=0;
    if(ok) printf("PCIE1_FRAME id=1 bytes=%u\n",(unsigned)FRAME_BYTES);
    return ok;
}
static int replay(const char *input,const char *output) {
    uint8_t raw[TRANSFER_BYTES];
    FILE *f=fopen(input,"rb");
    if(!f) { perror(input); return 1; }
    int exact=fread(raw,1,sizeof(raw),f)==sizeof(raw) && fgetc(f)==EOF && !ferror(f);
    fclose(f);
    const uint8_t *tail=raw+FRAME_BYTES;
    if(!exact || !valid_trailer(read_le32(tail),read_le32(tail+4),read_le32(tail+8),read_le32(tail+12))) {
        fprintf(stderr,"Invalid FACE96 frame length or trailer\n");
        return 1;
    }
    return save_frame(output,raw)?0:1;
}
#ifndef _WIN32
struct dma_setup {
    uint32_t src_phys_addr, dst_phys_addr, direction, chunk_size, total_size;
};

static int id_matches(const char *base,const char *name) {
    char path[160];
    unsigned id=0;
    snprintf(path,sizeof(path),"%s/%s",base,name);
    FILE *f=fopen(path,"r");
    if(!f) return 0;
    int ok=fscanf(f,"%x",&id)==1 && id==0x0755;
    fclose(f);
    return ok;
}

static int receive_dma(int argc,char **argv) {
    unsigned domain,bus,device,function;
    char extra;
    if(argc!=3 || strlen(argv[1])!=12 ||
       sscanf(argv[1],"%4x:%2x:%2x.%1x%c",&domain,&bus,&device,&function,&extra)!=4 ||
       device>31 || function>7) {
        fprintf(stderr,"usage: %s 0000:01:00.0 output.rgb565\n",argv[0]);
        return 2;
    }
    char base[128],path[160];
    snprintf(base,sizeof(base),"/sys/bus/pci/devices/%04x:%02x:%02x.%x",domain,bus,device,function);
    if(!id_matches(base,"vendor") || !id_matches(base,"device")) {
        fprintf(stderr,"expected PCIe endpoint 0755:0755\n");
        return 1;
    }
    snprintf(path,sizeof(path),"%s/config",base);
    int config=open(path,O_RDONLY);
    uint8_t cmd[2];
    if(config<0 || pread(config,cmd,sizeof(cmd),4)!=(ssize_t)sizeof(cmd) || (cmd[0]&6)!=6) {
        fprintf(stderr,"PCI memory space and bus mastering must be enabled by the RK driver\n");
        return 1;
    }
    close(config);
    snprintf(path,sizeof(path),"%s/resource1",base);
    int bar_fd=open(path,O_RDWR|O_SYNC);
    if(bar_fd<0) { perror(path); return 1; }
    volatile uint32_t *bar=mmap(NULL,4096,PROT_READ|PROT_WRITE,MAP_SHARED,bar_fd,0);
    if(bar==MAP_FAILED) { perror("BAR1 mmap"); return 1; }
    int dma=open("/dev/pcie_dma_memcpy",O_RDWR);
    if(dma<0) { perror("DMA driver"); return 1; }
    struct dma_setup setup={0x01000000,0,0,TRANSFER_BYTES,TRANSFER_BYTES};
    int address=ioctl(dma,0x01000000,&setup);
    if(address<=0 || (address&4095)) {
        fprintf(stderr,"driver must return a valid page-aligned 32-bit DMA address\n");
        if(address>0) ioctl(dma,0x04000000,0);
        return 1;
    }
    void *buffer=mmap(NULL,TRANSFER_BYTES,PROT_READ|PROT_WRITE,MAP_SHARED,dma,0);
    if(buffer==MAP_FAILED) {
        perror("DMA mmap");
        ioctl(dma,0x04000000,0);
        return 1;
    }
    memset(buffer,0,TRANSFER_BYTES);
    __sync_synchronize();
    bar[0x110/4]=(uint32_t)address;
    __sync_synchronize();
    bar[0x100/4]=(1u<<24)|(TRANSFER_BYTES/4-1u);
    __sync_synchronize();

    volatile uint32_t *tail=(volatile uint32_t *)((char*)buffer+FRAME_BYTES);
    struct timespec delay={0,1000000};
    unsigned ticks=0;
    for(;;) {
        if(valid_trailer(tail[0],tail[1],tail[2],tail[3])) break;
        if(++ticks%5000==0)
            fprintf(stderr,"Waiting for frame trailer. Keep DMA mapped until FPGA is stopped or frame completes.\n");
        nanosleep(&delay,NULL);
    }
    __sync_synchronize();
    int ok=save_frame(argv[2],buffer);
    munmap(buffer,TRANSFER_BYTES);
    ioctl(dma,0x04000000,0);
    close(dma);
    munmap((void*)bar,4096);
    close(bar_fd);
    return ok?0:1;
}
#endif

int main(int argc,char **argv) {
    if(argc==4 && strcmp(argv[1],"--replay")==0) return replay(argv[2],argv[3]);
#ifndef _WIN32
    return receive_dma(argc,argv);
#else
    fprintf(stderr,"usage: %s --replay capture.bin output.rgb565\n",argv[0]);
    return 2;
#endif
}
