#ifdef TARGET_LIBRARY
#error Library flags leaked into consumer
#endif
#ifndef TARGET_APP
#error Missing executable flags
#endif
static_assert(FLAG_VALUE == 1);
int value();
int main() { return value() != 2; }
