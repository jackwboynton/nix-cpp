export module target.flags;
#ifndef TARGET_LIBRARY
#error Missing module flags
#endif
static_assert(FLAG_VALUE == 2);
export int module_value() { return FLAG_VALUE; }
