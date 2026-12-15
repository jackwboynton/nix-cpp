#ifndef TARGET_LIBRARY
#error Missing inherited library flags
#endif
static_assert(FLAG_VALUE == 2);
int value();
int main() { return value() != 2; }
