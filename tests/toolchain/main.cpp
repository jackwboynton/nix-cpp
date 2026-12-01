#ifndef __clang__
#error expected the explicitly selected Clang toolchain
#endif
#include <zlib.h>
int main() { return zlibVersion() == nullptr; }
