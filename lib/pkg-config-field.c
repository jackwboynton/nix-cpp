/* Read an unflattened field through libpkgconf, retaining its variable expansion
 * and escaping. The CLI's graph solver may inspect private Requires even when a
 * maximum traversal depth is supplied. */
#include <libpkgconf/libpkgconf.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static bool report(const char *message, const pkgconf_client_t *client, void *data) {
    (void)client;
    (void)data;
    fputs(message, stderr);
    return true;
}

int main(int argc, char **argv) {
    if (argc != 3) return 2;
    const pkgconf_cross_personality_t *personality = pkgconf_cross_personality_default();
    pkgconf_client_t *client = pkgconf_client_new(report, NULL, personality);
    pkgconf_client_dir_list_build(client, personality);
    pkgconf_pkg_t *package = pkgconf_pkg_find(client, argv[2]);
    if (package == NULL) {
        fprintf(stderr, "Cannot find pkg-config module %s\n", argv[2]);
        pkgconf_client_free(client);
        return 1;
    }
    const pkgconf_list_t *field = NULL;
    if (!strcmp(argv[1], "Cflags")) field = &package->cflags;
    if (!strcmp(argv[1], "Cflags.private")) field = &package->cflags_private;
    if (!strcmp(argv[1], "Libs")) field = &package->libs;
    if (!strcmp(argv[1], "Libs.private")) field = &package->libs_private;
    if (field == NULL) return 2;
    char *text = pkgconf_fragment_render(field, true, NULL);
    if (text != NULL) { puts(text); free(text); }
    pkgconf_pkg_unref(client, package);
    pkgconf_client_free(client);
    return 0;
}
