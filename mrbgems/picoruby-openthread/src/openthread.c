#include "../include/openthread_glue.h"

#if defined(PICORB_VM_MRUBY)

#error "picoruby-openthread does not support the mruby VM yet."

#elif defined(PICORB_VM_MRUBYC)

#include "mrubyc/openthread.c"

#endif
