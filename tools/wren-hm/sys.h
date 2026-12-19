#ifndef sys_h
#define sys_h

#include "wren.h"

void sysGetenv(WrenVM* vm);
void sysSetenv(WrenVM* vm);
void sysUnsetenv(WrenVM* vm);
void sysMkdtemp(WrenVM* vm);
void sysChmod(WrenVM* vm);
void sysFileMode(WrenVM* vm);
void sysIsExecutable(WrenVM* vm);
void sysRun(WrenVM* vm);
void sysTime(WrenVM* vm);
void sysOut(WrenVM* vm);
void sysErr(WrenVM* vm);
void sysExit(WrenVM* vm);
void sysExec(WrenVM* vm);
void sysSpawn(WrenVM* vm);
void sysPoll(WrenVM* vm);
void sysWait(WrenVM* vm);
void sysKill(WrenVM* vm);
void sysWatch(WrenVM* vm);
void sysUnwatch(WrenVM* vm);
void sysSleep(WrenVM* vm);
void sysIsSocket(WrenVM* vm);
void sysUid(WrenVM* vm);
void sysSelfExe(WrenVM* vm);

#endif
