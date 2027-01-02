{
  config,
  hostFacts,
  myLib,
  ...
}:
myLib.mkModule config "login-shell" {
  programs.fish.enable = true;

  system.activationScripts.postActivation.text = ''
    fishPath="/run/current-system/sw/bin/fish"

    if ! grep -qxF "$fishPath" /etc/shells; then
      echo "Adding $fishPath to /etc/shells" >&2
      echo "$fishPath" >> /etc/shells
    fi

    currentShell=$(/usr/bin/dscl . -read /Users/${hostFacts.username} UserShell 2>/dev/null | awk '{print $2}')
    if [ "$currentShell" != "$fishPath" ]; then
      echo "Setting ${hostFacts.username}'s login shell to $fishPath" >&2
      /usr/bin/dscl . -change /Users/${hostFacts.username} UserShell "$currentShell" "$fishPath"
    fi
  '';
}
