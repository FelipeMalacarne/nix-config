{ inputs, self, ... }:
{
  flake.nixosConfigurations = {
    zaros = inputs.nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      specialArgs = { inherit inputs self; };
      modules = [ ../../hosts/zaros ];
    };
    saradomin = inputs.nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      specialArgs = { inherit inputs self; };
      modules = [ ../../hosts/saradomin ];
    };
    "saradomin-zfs" = inputs.nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      specialArgs = { inherit inputs self; };
      modules = [ ../../hosts/saradomin-zfs ];
    };
    "saradomin-vm" = inputs.nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      specialArgs = { inherit inputs self; };
      modules = [ ../../hosts/saradomin-vm ];
    };
    installer = inputs.nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      specialArgs = { inherit inputs self; };
      modules = [ ../../hosts/installer ];
    };
  };

  flake.darwinConfigurations.macbook = inputs.darwin.lib.darwinSystem {
    system = "aarch64-darwin";
    specialArgs = { inherit inputs self; };
    modules = [ ../../hosts/macbook ];
  };

  perSystem =
    { lib, system, ... }:
    {
      packages = lib.optionalAttrs (system == "x86_64-linux") {
        installer-iso = self.nixosConfigurations.installer.config.system.build.isoImage;
      };
    };
}
