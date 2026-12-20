#pragma once
#include "xil_types.h"
#define XIIC_STOP 0
#define XIIC_REPEATED_START 1
#define XII_REPEATED_START_OPTION 1
unsigned XIic_Send(u32 base, u8 addr, u8 *buf, unsigned n, u8 opt);
unsigned XIic_Recv(u32 base, u8 addr, u8 *buf, unsigned n, u8 opt);
