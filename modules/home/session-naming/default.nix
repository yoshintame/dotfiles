{
  config,
  lib,
  myLib,
  ...
}:
let
  sopsFile = ./secrets.yaml;
  key = "ANTHROPIC_API_KEY";
  namespaceReady = config.stencil.enable && builtins.pathExists sopsFile;
  keyReady = namespaceReady && builtins.elem key config.stencil.namespaces.session-naming.keys;
in
myLib.mkModule config "session-naming" {
  stencil.namespaces = lib.mkIf namespaceReady { session-naming.sopsFile = sopsFile; };

  xdg.configFile."agent-harness/session-naming.json" = lib.mkIf keyReady {
    text = builtins.toJSON { apiKeyFile = config.stencil.refs.session-naming.${key}; };
  };
}
