{
  inputs = {
    nixpkgs = {
      url = "github:NixOS/nixpkgs/nixos-unstable";
    };
    flake-parts = {
      url = "github:hercules-ci/flake-parts";
    };
  };

  outputs = {
    self,
    nixpkgs,
    flake-parts,
    ...
  } @ inputs: let
    system = "x86_64-linux";

    pkgs = import nixpkgs {
      inherit system;
    };

    mkBluetoothKernelModule = {
      pkgs,
      lib,
      kernel ? pkgs.linuxPackages_latest.kernel,
    }:
      pkgs.stdenv.mkDerivation {
        pname = "bluetooth-kernel-module";
        inherit (kernel) src version postPatch nativeBuildInputs;

        kernel_dev = kernel.dev;
        kernelVersion = kernel.modDirVersion;

        modulePath = "drivers/bluetooth";

        buildPhase = ''
          BUILT_KERNEL=$kernel_dev/lib/modules/$kernelVersion/build

          cp $BUILT_KERNEL/Module.symvers .
          cp $BUILT_KERNEL/.config        .
          cp $kernel_dev/vmlinux          .

          make "-j$NIX_BUILD_CORES" modules_prepare
          make "-j$NIX_BUILD_CORES" M=$modulePath modules
        '';

        installPhase = ''
          make \
            INSTALL_MOD_PATH="$out" \
            XZ="xz -T$NIX_BUILD_CORES" \
            M="$modulePath" \
            modules_install
        '';

        meta = {
          description = "Bluetooth kernel module with patch for MT7927 chips";
          license = lib.licenses.gpl3;
        };
      };

    mkFirmware = {archive}:
      pkgs.stdenv.mkDerivation rec {
        pname = "mt6639-firmware";
        version = "1.0";
        src = archive;
        nativeBuildInputs = [pkgs.python3];
        dontUnpack = true;
        installPhase = ''
          mkdir -p $out/lib/firmware/mediatek/mt6639
          python3 ${./extract_firmware.py} ${src} $out/lib/firmware/mediatek/mt6639/BT_RAM_CODE_MT6639_2_1_hdr.bin
        '';
      };
  in
    flake-parts.lib.mkFlake {inherit inputs;} {
      imports = [inputs.flake-parts.flakeModules.easyOverlay];
      systems = [system];
      perSystem = {
        config,
        system,
        ...
      }: {
        formatter = pkgs.alejandra;

        devShells = {
          default = pkgs.mkShell {
            buildInputs = [pkgs.python3];
          };
        };
      };

      flake = {
        nixosModules = {
          default = {
            config,
            pkgs,
            lib,
            ...
          }: let
            cfg = config.mt6639;
          in {
            options = {
              mt6639 = {
                enable = lib.mkEnableOption "Enable MT6639 Bluetooth support";

                archive = lib.mkOption {
                  type = lib.types.path;
                };

                package = lib.mkOption {
                  type = lib.types.package;
                  default = pkgs.callPackage mkBluetoothKernelModule {inherit (config.boot.kernelPackages) kernel;};
                };

                patchedPackage = lib.mkOption {
                  type = lib.types.package;
                  default = cfg.package.overrideAttrs (_: {
                    patches = [./patches/mt6639-bt-6.19.patch];
                  });
                };
              };
            };

            config = lib.mkIf cfg.enable {
              hardware = {
                firmware = [(mkFirmware {inherit (cfg) archive;})];
              };
              boot = {
                extraModulePackages = [cfg.patchedPackage];
              };
            };
          };
        };
      };
    };
}
