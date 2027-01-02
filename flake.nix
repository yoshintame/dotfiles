{
  description = "yoshintame dotfiles — nix-darwin + home-manager on flake-parts + easy-hosts";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";
    nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixos-unstable";
    nixpkgs-darwin.url = "github:NixOS/nixpkgs/nixpkgs-26.05-darwin";

    flake-parts.url = "github:hercules-ci/flake-parts";
    easy-hosts.url = "github:tgirlcloud/easy-hosts";

    treefmt-nix = {
      url = "github:numtide/treefmt-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nix-darwin = {
      url = "github:nix-darwin/nix-darwin/nix-darwin-26.05";
      inputs.nixpkgs.follows = "nixpkgs-darwin";
    };

    determinate.url = "https://flakehub.com/f/DeterminateSystems/determinate/3";

    home-manager = {
      url = "github:nix-community/home-manager/release-26.05";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nixos-wsl = {
      url = "github:nix-community/NixOS-WSL/release-26.05";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nix-win = {
      url = "github:yoshintame/nix-win";
      inputs.flake-parts.follows = "flake-parts";
    };

    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    srvos = {
      url = "github:nix-community/srvos";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    nix-stencil = {
      url = "github:yoshintame/nix-stencil/v0.4.0";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.sops-nix.follows = "sops-nix";
      inputs.home-manager.follows = "home-manager";
      inputs.flake-parts.follows = "flake-parts";
      inputs.treefmt-nix.follows = "treefmt-nix";
    };

    nix-link = {
      url = "github:yoshintame/nix-link/v0.1.0";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.home-manager.follows = "home-manager";
      inputs.flake-parts.follows = "flake-parts";
      inputs.treefmt-nix.follows = "treefmt-nix";
    };

    karabiner-config = {
      url = "github:yoshintame/karabiner-config/ca828a3a1d0fca829682593474cc510435a1b72a";
      flake = false;
    };

    hammerspoon-config = {
      url = "github:yoshintame/hammerspoon-config/ba01856ddb72bc9e0f34ac9ed0d9cf90099c15e7";
      flake = false;
    };

    agent-harness = {
      url = "github:yoshintame/agent-harness/d9143d563f11f6bd8ab44421c90f27efd85a5b8f";
      inputs.nix-link.follows = "nix-link";
    };

    homelab = {
      url = "git+ssh://git@github.com/yoshintame/lasthaze-homelab";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.nixpkgs-prod.follows = "nixpkgs";
      inputs.nix-stencil.follows = "nix-stencil";
    };

    edge = {
      url = "git+ssh://git@github.com/yoshintame/lasthaze-edge";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.disko.follows = "disko";
      inputs.sops-nix.follows = "sops-nix";
      inputs.srvos.follows = "srvos";
    };
  };

  outputs =
    inputs@{
      flake-parts,
      easy-hosts,
      treefmt-nix,
      ...
    }:
    let
      myLib = import ./lib { inherit (inputs.nixpkgs) lib; };
      flakeArgs = {
        inherit inputs;
        specialArgs = { inherit myLib; };
      };
      edgeFacts = import ./hosts/lasthaze-edge/facts.nix;
      homelabFacts = import ./hosts/lasthaze-homelab/facts.nix;
      homeManagerModule = {
        darwin = inputs.home-manager.darwinModules.home-manager;
        nixos = inputs.home-manager.nixosModules.home-manager;
      };
      systemAspects = {
        darwin = [
          ./modules/darwin/macos-defaults
          ./modules/darwin/homebrew
          ./modules/darwin/session-env
          ./modules/darwin/home-dns
          ./modules/darwin/nix
          ./modules/darwin/login-shell
          ./modules/darwin/power
          ./modules/darwin/users
        ];
        nixos = [
          inputs.nixos-wsl.nixosModules.default
          inputs.nix-win.nixosModules.default
          ./modules/nixos/base
          ./modules/nixos/ssh
          ./modules/nixos/users
          ./modules/nixos/tailscale
          ./modules/nixos/sops-age-key
          ./modules/nixos/sysctl-hardening
          ./modules/nixos/monitor
          ./modules/nixos/wsl
          ./modules/nixos/windows-defaults
          ./modules/nixos/windows-openssh
          ./modules/nixos/windows-power
          ./modules/nixos/windows-nilesoft-shell
          ./modules/nixos/windows-windhawk
          ./modules/nixos/windows-cursor
          ./modules/nixos/windows-paseo
        ];
      };
    in
    flake-parts.lib.mkFlake flakeArgs {
      imports = [
        easy-hosts.flakeModule
        treefmt-nix.flakeModule
        ./parts/dev.nix
        ./parts/edge.nix
        ./parts/lasthaze-ru.nix
      ];

      systems = [
        "aarch64-darwin"
        "x86_64-linux"
      ];

      easy-hosts = {
        shared = {
          modules = [ ./modules/home-manager.nix ];
          specialArgs = { inherit myLib; };
        };

        perClass = class: {
          modules = [ homeManagerModule.${class} ] ++ systemAspects.${class};
        };

        hosts = {
          lasthaze-mbp = {
            arch = "aarch64";
            class = "darwin";
            nixpkgs = inputs.nixpkgs-darwin;
            path = ./hosts/lasthaze-mbp;
            specialArgs = {
              flakeRoot = "/Users/yoshintame/.dotfiles";
              hostFacts = import ./hosts/lasthaze-mbp/facts.nix;
              inherit edgeFacts homelabFacts;
            };
            modules = [
              inputs.determinate.darwinModules.default
              inputs.agent-harness.darwinModules.default
              (
                { lib, ... }:
                {
                  networking.hostName = lib.mkForce null;
                }
              )
            ];
          };

          lasthaze-homelab = {
            arch = "x86_64";
            class = "nixos";
            path = ./hosts/lasthaze-homelab;
            specialArgs = {
              flakeRoot = "/var/lib/homelab-deploy/dotfiles";
              inherit edgeFacts homelabFacts;
            };
            modules = [
              inputs.homelab.nixosModules.default
              inputs.disko.nixosModules.disko
              inputs.srvos.nixosModules.server
            ];
          };

          lasthaze-edge = {
            arch = "x86_64";
            class = "nixos";
            path = ./hosts/lasthaze-edge;
            specialArgs = {
              flakeRoot = "/var/lib/edge-deploy/dotfiles";
              gatusPackage = inputs.nixpkgs-unstable.legacyPackages.x86_64-linux.gatus;
              inherit edgeFacts homelabFacts;
              monitoringTargets = {
                homelab = inputs.self.nixosConfigurations.lasthaze-homelab.config.homelab.monitoringTargets;
                mbp =
                  inputs.self.darwinConfigurations.lasthaze-mbp.config.home-manager.users.yoshintame.my.resticprofile.monitoringTargets;
              };
            };
            modules = [
              inputs.edge.nixosModules.proxy
              inputs.disko.nixosModules.disko
              inputs.srvos.nixosModules.server
              inputs.sops-nix.nixosModules.sops
            ];
          };

          lasthaze-gaming = {
            arch = "x86_64";
            class = "nixos";
            path = ./hosts/lasthaze-gaming;
            specialArgs.flakeRoot = "/home/yoshintame/.dotfiles";
          };

          lasthaze-ru = {
            arch = "x86_64";
            class = "nixos";
            path = ./hosts/lasthaze-ru;
            specialArgs.flakeRoot = "/var/lib/lasthaze-ru-deploy/dotfiles";
            modules = [
              inputs.disko.nixosModules.disko
              inputs.srvos.nixosModules.server
              inputs.sops-nix.nixosModules.sops
            ];
          };
        };
      };
    };
}
