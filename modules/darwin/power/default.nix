{
  config,
  hostFacts,
  myLib,
  ...
}:
myLib.mkModule config "power" {
  power.sleep = {
    display = 3;
    computer = 30;
  };

  security.sudo.extraConfig = ''
    ${hostFacts.username} ALL = (root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1
  '';
}
