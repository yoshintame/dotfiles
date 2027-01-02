{
  config,
  hostFacts,
  myLib,
  ...
}:
myLib.mkModule config "users" {
  users.users.${hostFacts.username} = {
    name = hostFacts.username;
    home = hostFacts.homeDir;
  };
}
