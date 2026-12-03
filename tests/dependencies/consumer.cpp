#if !defined(COMPONENT_API) || defined(SELECTED_API) || defined(LEAF_PRIVATE)
#error private compile requirements leaked across installed component
#endif
int component();
int main() { return component() != 7; }
