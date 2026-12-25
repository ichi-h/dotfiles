{
  description = "dotfiles";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";

    nix-darwin = {
      url = "github:nix-darwin/nix-darwin";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # xremap.url = "github:xremap/nix-flake";
  };

  outputs =
    {
      self,
      nixpkgs,
      nix-darwin,
      home-manager,
      # xremap,
      ...
    }@inputs:
    let
      inherit (self) outputs;
    in
    {
      nixosConfigurations = {
        tokiwa = inputs.nixpkgs.lib.nixosSystem {
          system = "x86_64-linux";
          specialArgs = {
            inherit inputs outputs;
            vars = import ./vars;
            impurelibs = import ./impurelibs;
          };
          modules = [
            ./hosts/tokiwa/configuration.nix
            # xremap.nixosModules.default
          ];
        };

        hanaakari = inputs.nixpkgs.lib.nixosSystem {
          system = "x86_64-linux";
          specialArgs = {
            inherit inputs outputs;
            vars = import ./vars;
            impurelibs = import ./impurelibs;
          };
          modules = [
            ./hosts/hanaakari/configuration.nix
            # xremap.nixosModules.default
          ];
        };

        yomogi = inputs.nixpkgs.lib.nixosSystem {
          system = "aarch64-linux";
          specialArgs = {
            inherit inputs outputs;
            vars = import ./vars;
            impurelibs = import ./impurelibs;
          };
          modules = [
            ./hosts/yomogi/configuration.nix
          ];
        };

        shiosai = inputs.nixpkgs.lib.nixosSystem {
          system = "x86_64-linux";
          specialArgs = {
            inherit inputs outputs;
            vars = import ./vars;
            impurelibs = import ./impurelibs;
          };
          modules = [
            ./hosts/shiosai/configuration.nix
          ];
        };
      };

      homeConfigurations = {
        "linux-core-x86" = home-manager.lib.homeManagerConfiguration {
          pkgs = nixpkgs.legacyPackages.x86_64-linux;
          extraSpecialArgs = {
            inherit
              inputs
              outputs
              ;
            vars = import ./vars;
            impurelibs = import ./impurelibs;
          };
          modules = [ ./home/linux/core.nix ];
        };
        "linux-dev-x86" = home-manager.lib.homeManagerConfiguration {
          pkgs = nixpkgs.legacyPackages.x86_64-linux;
          extraSpecialArgs = {
            inherit
              inputs
              outputs
              ;
            vars = import ./vars;
            impurelibs = import ./impurelibs;
          };
          modules = [ ./home/linux/dev.nix ];
        };
        "linux-desktop-x86" = home-manager.lib.homeManagerConfiguration {
          pkgs = nixpkgs.legacyPackages.x86_64-linux;
          extraSpecialArgs = {
            inherit
              inputs
              outputs
              ;
            vars = import ./vars;
            impurelibs = import ./impurelibs;
          };
          modules = [ ./home/linux/desktop.nix ];
        };
        "linux-core-aarch64" = home-manager.lib.homeManagerConfiguration {
          pkgs = nixpkgs.legacyPackages.aarch64-linux;
          extraSpecialArgs = {
            inherit
              inputs
              outputs
              ;
            vars = import ./vars;
            impurelibs = import ./impurelibs;
          };
          modules = [ ./home/linux/core.nix ];
        };
        "darwin" = home-manager.lib.homeManagerConfiguration {
          pkgs = nixpkgs.legacyPackages.aarch64-darwin;
          extraSpecialArgs = {
            inherit
              inputs
              outputs
              ;
            vars = import ./vars;
            impurelibs = import ./impurelibs;
          };
          modules = [ ./home/darwin/home.nix ];
        };
      };

      darwinConfigurations = {
        koharubi = nix-darwin.lib.darwinSystem {
          system = "aarch64-darwin";
          specialArgs = {
            inherit inputs outputs self;
            vars = import ./vars;
            impurelibs = import ./impurelibs;
          };
          modules = [
            ./hosts/koharubi/configuration.nix
          ];
        };
        ukigumo = nix-darwin.lib.darwinSystem {
          system = "aarch64-darwin";
          specialArgs = {
            inherit inputs outputs self;
            vars = import ./vars;
            impurelibs = import ./impurelibs;
          };
          modules = [
            ./hosts/ukigumo/configuration.nix
          ];
        };
      };
    };
}
