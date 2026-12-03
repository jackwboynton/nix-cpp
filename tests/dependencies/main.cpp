#if !defined(SELECTED_API) || defined(LEAF_PRIVATE)
#error incorrect dependency visibility
#endif
int selected();
int main() { return selected() != 7; }
