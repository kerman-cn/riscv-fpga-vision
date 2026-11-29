#include "tile_stream.h"
static int dim(uint32_t n,uint32_t max){return n&&n<=max;}
static int mul(uint32_t a,uint32_t b,uint32_t *v){if(b&&a>AI_DDR_BYTES/b)return 0;*v=a*b;return 1;}
static int count(uint32_t a,uint32_t b,uint32_t c,uint32_t *v){return mul(a,b,v)&&mul(*v,c,v);}
static int fits(uint32_t a,uint32_t n){return n&&n<=AI_DDR_BYTES&&!(a&15)&&a<AI_DDR_BYTES&&((n+15u)&~15u)<=AI_DDR_BYTES-a;}
static int overlap(uint32_t a,uint32_t n,uint32_t b,uint32_t m){return a<b+((m+15u)&~15u)&&b<a+((n+15u)&~15u);}
static int read_range(uint32_t a,uint32_t n){uint32_t end=a+((n+15u)&~15u);return fits(a,n)&&((a>=0x04000000u&&end<=0x06000000u)||(a>=0x08000000u&&end<=0x0a000000u)||(a>=0x0c000000u&&end<=0x0d000000u));}
static int image(uint32_t h,uint32_t w,uint32_t c,uint32_t max){return dim(h,max)&&dim(w,max)&&dim(c,max);}
static int geometry(const uint32_t*d){return dim(d[15],7)&&dim(d[16],7)&&(d[17]==1||d[17]==2)&&(d[18]==1||d[18]==2)&&d[19]<=7&&d[20]<=7&&d[21]<=7&&d[22]<=7&&d[9]+d[21]+d[22]>=d[16]&&d[10]+d[19]+d[20]>=d[15]&&(d[9]+d[21]+d[22]-d[16])/d[18]+1==d[12]&&(d[10]+d[19]+d[20]-d[15])/d[17]+1==d[13];}
int tile_desc_validate(const uint32_t d[32],uint32_t slot){
 uint32_t op=d[2],a,b,w=0,b2=0;
 if(d[0]!=AI_ABI||d[1]!=slot||slot>=TILE_WINDOW||op>13||ai_crc32(d,124)!=d[31])return TILE_E_DESC;
 if(!count(d[9],d[10],d[11],&a)||!count(d[12],d[13],d[14],&b))return TILE_E_DESC;
 if(op==10){if(!mul(a,d[12],&a)||!count(d[13],d[10],d[11],&b)||!mul(b,d[14],&b))return TILE_E_DESC;}
 if(op==11||op==12){if(!mul(b,8,&b))return TILE_E_DESC;}
 if(op==13){if(!mul(a,8,&a))return TILE_E_DESC;}
 if(d[23]!=a||d[24]!=b||!read_range(d[3],a)||!fits(d[8],b)||overlap(d[3],a,d[8],b))return TILE_E_DESC;
 uint32_t end=d[8]+((b+15)&~15u);
 if(op==9){if(d[8]<0x08000000u||end>0x0a000000u)return TILE_E_DESC;}
 else if(d[8]<0x0c000000u||end>0x0d000000u)return TILE_E_DESC;
 if(op<8){
  if(!image(d[9],d[10],d[11],64)||!image(d[12],d[13],d[14],64)||d[28]||d[29]||d[30])return TILE_E_DESC;
  if(op==0||op==1||op==7){if(!geometry(d))return TILE_E_DESC;}
  else if(d[15]!=1||d[16]!=1||d[19]||d[20]||d[21]||d[22])return TILE_E_DESC;
  if(op==0||op==7){
   if(!count(d[14],d[16],d[15],&w)||!mul(w,d[11],&w)||!read_range(d[5],w)||!read_range(d[6],d[14]*4)||!read_range(d[7],d[14]*16)||d[27]||(!op&&d[4]))return TILE_E_DESC;
   if(overlap(d[5],w,d[8],b)||overlap(d[6],d[14]*4,d[8],b)||overlap(d[7],d[14]*16,d[8],b))return TILE_E_DESC;
   if(op==7&&(!read_range(d[4],256)||overlap(d[4],256,d[8],b)))return TILE_E_DESC;
  }else if(op==5||op==6){
   if(d[9]!=d[12]||d[10]!=d[13]||d[11]!=d[14]||d[17]!=1||d[18]!=1||d[27]||d[5]||d[6])return TILE_E_DESC;
   if(op==5&&(d[4]||!read_range(d[7],16)||overlap(d[7],16,d[8],b)))return TILE_E_DESC;
   if(op==6&&(d[7]||!read_range(d[4],256)||overlap(d[4],256,d[8],b)))return TILE_E_DESC;
  }else{
   if(d[5]||d[6]||d[7]||d[25]!=d[26])return TILE_E_DESC;
   if(op==1&&(d[14]!=d[11]||d[4]||d[27]))return TILE_E_DESC;
   if(op==2||op==3){
    if(d[9]!=d[12]||d[10]!=d[13]||d[17]!=1||d[18]!=1||!dim(d[27],64)||!count(d[9],d[10],d[27],&b2)||!read_range(d[4],b2)||overlap(d[4],b2,d[8],b))return TILE_E_DESC;
    if(op==2?(d[14]!=d[11]||d[27]!=d[11]):d[14]!=d[11]+d[27])return TILE_E_DESC;
   }
   if(op==4&&(d[17]!=2||d[18]!=2||d[12]!=d[9]*2||d[13]!=d[10]*2||d[14]!=d[11]||d[4]||d[27]))return TILE_E_DESC;
  }
 }else if(op==8||op==9){
  if(d[4]||d[5]||d[6]||d[7]||d[15]||d[16]||d[17]||d[18]||d[19]||d[20]||d[21]||d[22]||d[25]!=d[26])return TILE_E_DESC;
  if(op==8){if(!image(d[9],d[10],d[11],4096)||!image(d[12],d[13],d[14],64)||d[28]>1||d[27]>d[11]||d[14]>d[11]-d[27])return TILE_E_DESC;}
  else if(!image(d[9],d[10],d[11],64)||!image(d[12],d[13],d[14],4096)||d[28]||d[29]>d[12]||d[9]>d[12]-d[29]||d[30]>d[13]||d[10]>d[13]-d[30]||d[27]>d[14]||d[11]>d[14]-d[27])return TILE_E_DESC;
 }else if(op==10){
  if(!dim(d[9],4096)||!dim(d[10],7)||!dim(d[11],7)||!dim(d[12],4096)||!dim(d[13],64)||!dim(d[14],64)||d[4]||d[5]||d[6]||d[7]||d[25]||d[26]||d[28]||d[30])return TILE_E_DESC;
  for(unsigned i=15;i<=22;i++)if(d[i])return TILE_E_DESC;
  if(d[27]>d[9]||d[13]>d[9]-d[27]||d[29]>d[12]||d[14]>d[12]-d[29])return TILE_E_DESC;
 }else{
  if(!image(d[9],d[10],d[11],64)||!image(d[12],d[13],d[14],64)||d[27]||d[29]||d[30])return TILE_E_DESC;
  if(op==11||op==12){
   if(!geometry(d)||d[19]||d[20]||d[21]||d[22]||d[6]||d[7]||d[25]||d[26]||d[28]||!count(d[14],d[16],d[15],&w)||!mul(w,d[11],&w)||!read_range(d[5],w)||overlap(d[5],w,d[8],b))return TILE_E_DESC;
   if(op==11&&d[4])return TILE_E_DESC;
   if(op==12&&(!read_range(d[4],b)||(d[4]!=d[8]&&overlap(d[4],b,d[8],b))))return TILE_E_DESC;
  }else if(d[9]!=d[12]||d[10]!=d[13]||d[11]!=d[14]||d[5]||d[15]!=1||d[16]!=1||d[17]!=1||d[18]!=1||d[19]||d[20]||d[21]||d[22]||d[25]||d[28]>1||(!d[28]&&d[4])||!read_range(d[6],d[14]*4)||!read_range(d[7],d[14]*16)||overlap(d[6],d[14]*4,d[8],b)||overlap(d[7],d[14]*16,d[8],b)||(d[28]&&(!read_range(d[4],256)||overlap(d[4],256,d[8],b))))return TILE_E_DESC;
 }
 return TILE_OK;
}
