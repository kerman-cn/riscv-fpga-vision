#ifndef FACE96_MODEL_H
#define FACE96_MODEL_H
#define FACE96_STREAM 0x03f00000u
#define FACE96_CASE 0x03ff0000u
#define FACE96_CASE_MAGIC 0x39364346u
#define FACE96_CASES 2u
#define FACE96_PROFILES 2u
struct face96_case { uint32_t width,height,resized_width,resized_height,left,top; };
struct face96_head { uint32_t address,lut,side,stride; uint32_t anchor[3][2]; };
struct face96_profile { uint32_t jobs,layers,model_crc,stream_crc; };
static const struct face96_case face96_cases[] = {
 {501,501,96,96,0,0},
 {341,341,96,96,0,0},
};
static const struct face96_profile face96_profiles[] = {
 {1078u,114u,0x4415c9e0u,0x7525a9eau},
 {14u,1u,0x4415c9e0u,0xd44d1701u},
};
static const struct face96_head face96_heads[] = {
 {0x08004380u,0x041c7ca0u,12u,8u,{{271104,351744},{550912,719360},{416512,1990656}}},
 {0x08000900u,0x041c7ea0u,6u,16u,{{844800,1121280},{1218560,1700864},{1472512,1926144}}},
 {0x08000b90u,0x041c80a0u,3u,32u,{{1746944,2297856},{2123776,2633728},{2891776,3835904}}},
};
#endif
