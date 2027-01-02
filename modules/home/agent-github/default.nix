{
  config,
  lib,
  myLib,
  ...
}:
myLib.mkModule config "agent-github" (
  lib.mkIf (config.stencil.enable && builtins.pathExists ./secrets.yaml) {
    nixLink.links = {
      "~/.config/agent-github/credential-helper" = "modules/home/agent-github/bin/credential-helper";
      "~/.config/agent-github/pre-push" = "modules/home/agent-github/bin/pre-push";
    };

    stencil.files =
      lib.mapAttrs
        (_: template: {
          inherit template;
          sopsFile = ./secrets.yaml;
          mode = "0600";
        })
        {
          "~/.config/agent-github/excluded" = ./config/excluded.tmpl;
          "~/.config/agent-github/gitconfig" = ./config/gitconfig.tmpl;
          "~/.config/agent-github/signing-key" = ./config/signing-key.tmpl;
          "~/.config/agent-github/tokens" = ./config/tokens.tmpl;
        };
  }
)
