{ nixpkgs }:
let
  pkgs = import nixpkgs { };
in
pkgs.writeShellApplication {
  name = "uppercase-file";
  runtimeInputs = [ pkgs.coreutils ];
  runtimeEnv = { LC_ALL = "C"; };
  inheritPath = false;
  text = pkgs.lib.removePrefix "#!/bin/sh\n" (
    builtins.readFile ./uppercase-file.sh
  );
}
