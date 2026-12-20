#include <stdio.h>
#include <stdlib.h>
#include "idt_8t49n24x.h"
static u8 regs[1024]; static unsigned ptr; static int nw=0;
unsigned XIic_Send(u32 base, u8 addr, u8 *buf, unsigned n, u8 opt){
  ptr = (buf[0]<<8)|buf[1];
  if(n==3){ regs[ptr]=buf[2]; printf("W %04X %02X\n",ptr,buf[2]); nw++; }
  return n;
}
unsigned XIic_Recv(u32 base, u8 addr, u8 *buf, unsigned n, u8 opt){ for(unsigned i=0;i<n;i++) buf[i]=regs[ptr+i]; return n; }
int main(int argc,char**argv){
  long fout = argc>1? atol(argv[1]) : 148500000;
  for(unsigned i=0;i<sizeof(IDT_8T49N24x_Config_JA);i++) regs[i]=IDT_8T49N24x_Config_JA[i];
  regs[2]=0x00; regs[3]=0x60; regs[4]=0x60;
  int r=IDT_8T49N24x_Init(0,0x7C); printf("# init=%d\n",r);
  r=IDT_8T49N24x_SetClock(0,0x7C,40000000,fout,TRUE); printf("# setclock=%d writes=%d\n",r,nw);
  return 0;
}
