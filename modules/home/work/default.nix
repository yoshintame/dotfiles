{
  config,
  lib,
  options,
  pkgs,
  myLib,
  ...
}:
myLib.mkModule config "work" {
  sops.package = lib.mkIf config.stencil.enable (
    pkgs.writeShellApplication {
      name = "sops-install-secrets";
      runtimeInputs = [ pkgs.coreutils ];
      runtimeEnv = {
        SOPS_INSTALL_SECRETS = lib.getExe' options.sops.package.default "sops-install-secrets";
        HOST_LIST_PATH_FILE = config.stencil.refs.work.SSH_HOSTS_PATH;
        HOST_LIST_LINK = "${config.home.homeDirectory}/.config/ssh/20-work-hosts.conf";
      };
      text = builtins.readFile ./config/install-secrets-with-host-list.sh;
    }
  );

  stencil.files = lib.mkMerge [
    (lib.mapAttrs
      (_: template: {
        inherit template;
        sopsFile = ./secrets.yaml;
      })
      {
        "~/.gitconfig.local" = ./config/gitconfig.local.tmpl;
        "~/.config/git-profiles/work-1" = ./config/git-profile-1.tmpl;
        "~/.config/git-profiles/work-2" = ./config/git-profile-2.tmpl;
        "~/.config/ssh/10-work.conf" = ./config/ssh-hosts.conf.tmpl;
        "~/.config/agent-harness/work-contacts.md" = ./config/contacts.md.tmpl;
      }
    )
    { "~/.config/ssh/10-work.conf".mode = "0600"; }
  ];
}
