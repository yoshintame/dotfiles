{ config, myLib, ... }:
myLib.mkModule config "localias" {
  stencil.files."~/.config/localias.yaml" = {
    template = ./config/localias.yaml.tmpl;
    sopsFile = ./secrets.yaml;
    mode = "0600";
  };
}
