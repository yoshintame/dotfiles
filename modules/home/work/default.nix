{
  config,
  lib,
  myLib,
  ...
}:
myLib.mkModule config "work" {
  stencil.files =
    lib.mapAttrs
      (_: template: {
        inherit template;
        sopsFile = ./secrets.yaml;
      })
      {
        "~/.gitconfig.local" = ./config/gitconfig.local.tmpl;
        "~/.config/git-profiles/work-1" = ./config/git-profile-1.tmpl;
        "~/.config/git-profiles/work-2" = ./config/git-profile-2.tmpl;
        "~/.config/ssh/10-work.conf" = ./config/ssh-hosts.conf.tmpl;
        "~/.config/ssh/20-work-hosts.conf" = ./config/ssh-hosts-include.conf.tmpl;
        "~/.config/agent-harness/work-contacts.md" = ./config/contacts.md.tmpl;
      };
}
