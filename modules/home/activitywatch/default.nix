{
  config,
  myLib,
  ...
}:
myLib.mkModule config "activitywatch" {
  launchd.agents.activitywatch = {
    enable = true;
    config = {
      # Same label and plist name as the app's own "Start at login" item, so it cannot add a second agent.
      Label = "net.activitywatch.aw-qt";
      ProgramArguments = [ "/Applications/ActivityWatch.app/Contents/MacOS/aw-qt" ];
      RunAtLoad = true;
      ProcessType = "Interactive";
      LimitLoadToSessionType = "Aqua";
    };
  };
}
