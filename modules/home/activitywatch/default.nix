{
  config,
  myLib,
  ...
}:
myLib.mkModule config "activitywatch" {
  launchd.agents.activitywatch = {
    enable = true;
    config = {
      ProgramArguments = [ "/Applications/ActivityWatch.app/Contents/MacOS/aw-qt" ];
      RunAtLoad = true;
      ProcessType = "Interactive";
      LimitLoadToSessionType = "Aqua";
    };
  };
}
