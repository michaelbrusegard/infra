{
  # Secure Boot as Omarchy sets it up on this laptop: sbctl's own keys in the
  # firmware next to Microsoft's and the built-in ones, and a signed
  # systemd-boot. lanzaboote cannot hand the kernel a device tree, so every
  # generation boots from a signed UKI that carries the tree beside the kernel,
  # initrd and command line, and the TPM can be bound to PCR 7 as elsewhere.
  flake.modules.nixos.piccolo =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      esp = config.boot.loader.efi.efiSysMountPoint;
      # The lanzaboote module, imported by the desktop bundle, persists it and
      # installs sbctl.
      inherit (config.boot.lanzaboote) pkiBundle;
      # A UKI holds the kernel and initrd uncompressed in size, about 100 MB,
      # and the ESP is 1 GB.
      limit = 5;

      install = pkgs.writeShellApplication {
        name = "piccolo-install-boot";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.gnused
          pkgs.sbsigntool
          pkgs.systemdUkify
        ];
        text = ''
          esp=${esp}
          keys=${pkiBundle}/keys/db
          loader=${config.systemd.package}/lib/systemd/boot/efi/systemd-bootaa64.efi
          stub=${pkgs.systemdUkify}/lib/systemd/boot/efi/linuxaa64.efi.stub
          profiles=/nix/var/nix/profiles

          # Unsigned until sbctl has made keys, so a fresh install still boots
          # with Secure Boot off.
          signed=0
          [[ -r $keys/db.key && -r $keys/db.pem ]] && signed=1

          verified() {
            ((signed)) && sbverify --cert "$keys/db.pem" "$1" >/dev/null 2>&1
          }

          mkdir -p "$esp/EFI/systemd" "$esp/EFI/BOOT" "$esp/EFI/Linux" "$esp/loader"

          for target in "$esp/EFI/systemd/systemd-bootaa64.efi" "$esp/EFI/BOOT/BOOTAA64.EFI"; do
            if ! cmp -s "$loader" "$target.source" 2>/dev/null || { ((signed)) && ! verified "$target"; }; then
              if ((signed)); then
                sbsign --key "$keys/db.key" --cert "$keys/db.pem" --output "$target.tmp" "$loader"
              else
                cp "$loader" "$target.tmp"
              fi
              mv "$target.tmp" "$target"
              cp "$loader" "$target.source"
            fi
          done

          mapfile -t generations < <(
            for link in "$profiles"/system-*-link; do
              basename "$link" | sed -n 's/^system-\([0-9]*\)-link$/\1/p'
            done | sort -n | tail -n ${toString limit}
          )

          declare -A wanted
          for n in "''${generations[@]}"; do
            toplevel=$(readlink -f "$profiles/system-$n-link")
            wanted["nixos-generation-$n-$(basename "$toplevel" | cut -c1-8).efi"]=$n
          done

          # Old images go first: the ESP holds only a few at once.
          rm -rf "$esp/EFI/nixos" "$esp"/loader/entries/nixos-generation-*.conf
          for image in "$esp"/EFI/Linux/nixos-generation-*.efi; do
            [[ -e $image && -z ''${wanted[$(basename "$image")]:-} ]] && rm -f "$image"
          done

          for name in "''${!wanted[@]}"; do
            n=''${wanted[$name]}
            image=$esp/EFI/Linux/$name
            [[ -e $image ]] && { ((!signed)) || verified "$image"; } && continue

            toplevel=$(readlink -f "$profiles/system-$n-link")
            osrel=$(mktemp)
            {
              sed -E '/^(PRETTY_NAME|IMAGE_VERSION)=/d' "$toplevel/etc/os-release"
              echo "PRETTY_NAME=\"NixOS (Generation $n)\""
              echo "IMAGE_VERSION=$n"
            } >"$osrel"
            args=(
              build
              --linux="$toplevel/kernel"
              --initrd="$toplevel/initrd"
              --cmdline="init=$toplevel/init $(<"$toplevel/kernel-params")"
              --devicetree="$toplevel/dtbs/${config.hardware.deviceTree.name}"
              --os-release="@$osrel"
              --stub="$stub"
              --output="$image.tmp"
            )
            ((signed)) && args+=(
              --signtool=sbsign
              --secureboot-private-key="$keys/db.key"
              --secureboot-certificate="$keys/db.pem"
            )
            ukify "''${args[@]}" >/dev/null
            mv "$image.tmp" "$image"
            rm -f "$osrel"
          done

          current=$(readlink "$profiles/system" | sed -n 's/^system-\([0-9]*\)-link$/\1/p')
          cat >"$esp/loader/loader.conf" <<EOF
          timeout 5
          default nixos-generation-$current-*
          editor no
          console-mode keep
          EOF
          sync
        '';
      };
    in
    {
      boot = {
        lanzaboote.enable = lib.mkForce false;
        loader = {
          systemd-boot.enable = lib.mkForce false;
          external = {
            enable = true;
            installHook = lib.getExe install;
          };
        };
      };
    };
}
