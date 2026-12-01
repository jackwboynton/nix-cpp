#if !defined(SELECTED_API) || defined(LEAF_PRIVATE)
#error incorrect dependency visibility
#endif
#include <fmt/format.h>
int selected();
int component() { return selected() + fmt::format("{}", selected()).size() - 1; }
