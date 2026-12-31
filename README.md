# nix-cpp

Declarative C++ builds using Nix and Ninja, with Nix as the single source of truth for library and executable dependencies. Nixpkgs supplies dependencies and toolchains, while Ninja handles parallel and incremental compilation.

> [!WARNING]
> **Experimental
>
> nix-cpp is under active development. The public API is unstable and may change without notice. Not recommended for production use. 

## Example

```nix
let
  cpp = nix-cpp.lib.mkCpp pkgs;

  project = cpp.project {
    name = "example";
    src = ./.;
    cxxFlags = "-std=c++23 -O2";

    targets = rec {
      math = cpp.library {
        name = "math";
        sources = [ "math.cpp" ];
        public.includes = [ "inc" ];
      };

      app = cpp.executable {
        name = "app";
        sources = [ "main.cpp" ];
        private.dependencies = [ math pkgs.fmt ];
        pkgConfig = [ "fmt" ];
      };
    };
  };
in
{
  packages.${system}.default = project;
  devShells.${system}.default = project.devShell;
}
```

## Safe C++ in the editor

Expose a second shell alongside your usual `project.devShell` on Apple Silicon
macOS or x86-64 Linux.

```nix
devShells.${system}.safe = project.safeDevShell;
```

Run `nix develop .#safe`, then `compdb` and `nvim .` from the project root.
The shell exports `CXX_LSP` with the absolute path to its `clangd`. Use it as
the editor's server command if the editor overrides `PATH`.
The shell provides [Safe C++](https://safe-c-project.github.io/) 0.5.14's
`clangd` and `safec++`. Only the shell's `compdb` selects the fork's
`clang++ -fsafe-cxx`. Builds, `run`, and `project.compdb` keep the project's
toolchain. The Safe C++ server uses experimental C++ module support and builds
its own modules from interface sources in the database.

Projects declaring modules build a patched clangd from the pinned Safe C
source on first use. This can take hours and several GiB of disk space. Nix
reuses that build across projects. The patch reports unresolved transitive
imports without reading from the editor's input pipe. It leaves Safe C++
diagnostics enabled. Projects without modules use the release binary.

Native precompiled
modules are incompatible, so dependencies available only as binaries may
not resolve. Regenerate `compile_commands.json` with the regular shell's
`compdb` and restart clangd when switching back.

To try the hello example from the nix-cpp checkout, run
`cd examples/hello` and `nix develop ../..#safe -c bash ../../tests/safe-devshell.sh`.

## Per-target compiler flags

Libraries and executables accept a `cxxFlags` string, appended after the project's
language flags for that target's C++, Objective-C++, and C++ module compilation:

```nix
script = cpp.library {
  name = "instronimbus-script";
  sources = [ "script.cpp" ];
  cxxFlags = "-Wno-c99-extensions";
};
```

These flags are private to the target: they are not exported to consumers or
passed to the linker. Generated `testSources` executables inherit their parent
target's flags. Objective-C (`.m`) sources continue to use `objcFlags` only.

## External libraries

Describe a library once with `cpp.external`, or put the same fields in its
package's `passthru.cppUsage`:

```nix
foo = cpp.external {
  package = pkgs.foo;
  linkage = "static";
  libraryFile = "lib/libfoo.a";
  definitions.public = [ "FOO_STATIC" ];
  privateDependencies = [ bar ];
};
# In each consumer:
private.dependencies = [ foo ];
```

`libraryFile` selects an exact file relative to `lib.getLib package`; a missing
archive fails the build. It does not rebuild the package or change its toolchain
or libc. `dependencies` exports compile usage; `privateDependencies` contributes
only to consumers' static links. Private link traversal stops at `linkage =
"shared"`. Header-only providers may use `linkage = "header-only"` without a file.

An explicit artifact owns its link interface: declare its other libraries through
dependencies, `linkLibraries`, `linkFlags`, or `pkgConfig`. `pkgConfig` retains its
existing behavior and describes additional library requirements; listing the exact
artifact's own module can add a competing `-l` flag. Use `cpp.pkgConfig` to import
the artifact's own metadata instead:

```nix
foo = cpp.pkgConfig {
  package = pkgs.foo;
  module = "foo";
  linkage = "static";
  libraryFile = "lib/libfoo.a";
  privateDependencies = [ bar ];
};
```

This reads that component's flags with pkgconf, replaces its `-lfoo` with the exact
artifact, and includes `Libs.private` only for static components. Declare providers
for its `Requires`/`Requires.private` edges; missing providers are errors. Shared
components do not pull in their private link requirements. Metadata extraction is
a build derivation, with no evaluation-time builds or alternative package set.
Use `dependencies` for providers needed by public headers, including ones whose
`.pc` file labels the link requirement private.

For a package set that already supplies static libraries, set
`pkgConfigStatic = true;` on `cpp.project` to keep ordinary package dependencies
and target `pkgConfig` lists. This uses pkgconf's `--static` compile and link
queries, including private fields and transitive requirements. Dependencies must
make those `.pc` files available, for example through `propagatedBuildInputs`.
The option defaults to false; it does not build static variants or force archive
selection when a package also contains shared libraries.

Each `project.targetPackages.<key>` library exports this metadata, including its
installed headers and modules. Depend on that package to select one component;
depend on the whole project to select all its libraries. Internal and installed
dependencies use the same graph, including private edges and cycle diagnostics.

`cpp.project.postBuild` runs after the aggregate output is assembled, with `$out`
available for staging assets. It is retained by `project.override`.

## Project compiler

Choose the application's compiler without replacing the dependency package set:

```nix
cpp.project {
  stdenv = pkgs.llvmPackages_23.stdenv;
  # ...
}
```

The selected stdenv is used for target builds, the development shell, modules,
LTO/archive tools, and compilation-database generation. Dependencies still come
from the packages you declare; this does not rebuild them with the new compiler
or establish C++ runtime compatibility for you.
Explicit library artifacts with known package platforms are checked for target
triple and libc mismatches before building.

Toolchain settings can adapt a supplied Nixpkgs stdenv without replacing its
compiler tools:

```nix
cpp.project {
  stdenv = customStdenv;
  optimization = 3;
  lto = true;
  toolchain = {
    ltoFlags = [ "-flto=full" ];
    bintools = null;
    archiveTool = "ar";
  };
  # ...
}
```

`bintools = null` preserves the supplied stdenv and compiler. Otherwise an
explicit Nixpkgs bintools package is selected with `overrideCC`; the default
still selects LLVM bintools for non-Darwin Clang LTO. `archiveTool = "ar"` uses
the environment's `AR`; `gcc-ar`, `llvm-ar`, or an executable path can be selected
explicitly. Optimization and `lto` remain project settings: overriding
`lto = false` removes the configured LTO flags from compilation and linking.

Platform setup and dependency recipes remain outside nix-cpp. Supply a stdenv
built with Nixpkgs compiler wrappers and stdenv adapters when these need changes.

## Executable outputs

For a linker that emits multiple files, declare their filenames on the target:

```nix
cpp.executable {
  name = "client";
  sources = [ "main.cpp" ];
  outputName = "client.js";
  linkOutputs = [ "client.wasm" ];
}
```

Ninja tracks the additional outputs and relinks if one disappears. The link must
produce every declared file. They are installed together in `bin`; `run client`
uses `outputName`. The compiler and any required runtime must still be configured.

## Tests

Set `testSources` on a library or executable to create a sibling executable named
`<name>-tests` (for example, `math-tests`). The test sources must provide their own
`main`. The generated target inherits includes, definitions, link flags, and
external/internal dependencies. Library tests also link against the library under
test; executable tests do not include the executable's sources (which may already
define `main`). Add any production sources they need explicitly to `testSources`.

Test executables are built and installed like any other executable and are
available in `project.targets` and through `build <name>-tests` in the development
shell. Run them with `run <name>-tests`; this builds the target if needed before
running it. In the Bash devshell, `run` and `build` tab-complete target names. An
empty `testSources` list does not create a target.

## Design principles

1. **One source of truth.** Build targets and dependencies are declared exclusively in Nix.
2. **Nixpkgs provides dependencies.** No separate package manager or dependency resolution system.
3. **Ninja is an execution detail.** Generated build files are not maintained manually.
4. **One build graph.** Hermetic builds and local development share the same target definitions.
5. **Minimal abstraction.** Prefer straightforward Nix expressions over another build configuration language.

## Status

Early development.

Currently supports C++ executables, static libraries, and internal dependency propagation.

External dependency adapters, broader platform support, and more advanced build features are inprogress.
