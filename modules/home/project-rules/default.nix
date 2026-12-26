{ config, myLib, ... }:
myLib.mkModule config "project-rules" {
  nixLink.links = {
    "~/.config/agent-harness/projects/yoshintame-live.toml" =
      "modules/home/project-rules/config/yoshintame-live.toml";
    "~/.config/agent-harness/projects/yoshintame.toml" =
      "modules/home/project-rules/config/yoshintame.toml";
  };
}
