#if !defined(PKGSTATIC_ROOT_STATIC) || !defined(PKGSTATIC_MIDDLE_STATIC) || !defined(PKGSTATIC_LEAF_STATIC)
#error Missing static pkg-config compile usage
#endif
int selected();
int main() { return selected() != 42; }
