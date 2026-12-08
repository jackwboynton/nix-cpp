#if defined(TARGET_LIBRARY) || defined(TARGET_APP)
#error Target flags leaked into unrelated target
#endif
static_assert(FLAG_VALUE == 1);
int main() { return 0; }
