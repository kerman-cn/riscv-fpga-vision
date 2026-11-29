#ifndef FACE96_LOAD_H
#define FACE96_LOAD_H
#define FACE96_REGION_COUNT 3u
struct face96_region { uint32_t address, bytes, crc; };
static const struct face96_region face96_regions[2][FACE96_REGION_COUNT]={
 {
  {0x04000000u,1868448u,0x70a6bcb2u},
  {0x03f00000u,138048u,0x90c2f568u},
  {0x08000000u,27648u,0x32e30ba8u},
 },
 {
  {0x04000000u,1868448u,0x70a6bcb2u},
  {0x03f00000u,138048u,0x90c2f568u},
  {0x08000000u,27648u,0x63c1672bu},
 },
};
#endif
