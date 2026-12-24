{
  config,
  lib,
  myLib,
  ...
}:
myLib.mkModule config "session-naming" (
  lib.mkIf (config.stencil.enable && builtins.pathExists ./secrets.yaml) {
    stencil.namespaces.session-naming.sopsFile = ./secrets.yaml;
    xdg.configFile."agent-harness/session-naming.json".text = builtins.toJSON {
      apiKeyFile = config.stencil.refs.session-naming.ANTHROPIC_API_KEY;
    };
  }
)
