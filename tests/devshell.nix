{ pkgs, cpp }:
let
  inherit (pkgs) lib;

  # Only the shell is realized. Synthetic paths exercise Ninja generation
  # without generating a source tree or compiling C++.
  mkShell =
    { groups, files }:
    let
      library =
        name: dependencies:
        cpp.library {
          inherit name;
          sources = builtins.genList (i: "${name}/unit${toString i}.cpp") files;
          public = {
            inherit dependencies;
            includes = [ "${name}/include" ];
          };
        };

      core = library "core" [ ];
      components = builtins.genList (
        i:
        let
          name = "group${toString i}";
          leaves = builtins.genList (j: library "${name}-lib${toString j}" [ core ]) 4;
        in
        {
          inherit leaves;
          parent = library name leaves;
        }
      ) groups;

      project = cpp.project {
        name = "devshell-bench";
        src = ./.;
        targets =
          lib.listToAttrs (
            map (t: lib.nameValuePair t.name t) (
              [ core ] ++ lib.concatMap (group: group.leaves ++ [ group.parent ]) components
            )
          )
          // {
            app = cpp.executable {
              name = "app";
              sources = [ "main.cpp" ];
              private.dependencies = map (group: group.parent) components;
            };
          };
      };
    in
    project.devShell;
in
{
  bench-small = mkShell {
    groups = 1;
    files = 1;
  };
  bench-large = mkShell {
    groups = 8;
    files = 16;
  };
}
