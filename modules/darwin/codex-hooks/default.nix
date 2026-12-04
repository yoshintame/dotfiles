{
  config,
  lib,
  pkgs,
  inputs,
  hostFacts,
  myLib,
  ...
}:
let
  live = hostFacts.sharedEnv.AGENT_HARNESS;
  pinned = "${inputs.agent-harness}";
  harness =
    if builtins.pathExists "${live}/codex/hooks.toml" then
      live
    else
      lib.warn "codex-hooks: no codex/hooks.toml in ${live}, using the pinned agent-harness" pinned;

  withHarness = hook: hook // { command = "${harness}/${hook.command}"; };

  requirements = {
    hooks = lib.mapAttrs (
      _: map (group: group // { hooks = map withHarness group.hooks; })
    ) (lib.importTOML "${harness}/codex/hooks.toml").hooks;
  };
in
myLib.mkModule config "codex-hooks" {
  environment.etc."codex/requirements.toml".source =
    (pkgs.formats.toml { }).generate "codex-requirements.toml"
      requirements;
}
