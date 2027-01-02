{ inputs, ... }: {
  # Omarchy's aarch64 kernel, built from its recipe at the pinned revision of
  # omarchy-pkgs: the kernel.org release, every patch in the order its PKGBUILD
  # applies them, its config, and the device tree fixes of its dtbs recipe.
  # The Yoga's display, battery, sleep and TPM fixes live in those patches, and
  # this is the combination Omarchy tests on this laptop.
  flake.modules.nixos.piccolo =
    { lib, pkgs, ... }:
    let
      # Copied out on their own, so a change elsewhere in omarchy-pkgs does not
      # rebuild the kernel.
      recipe =
        name:
        builtins.path {
          inherit name;
          path = "${inputs.omarchy-pkgs}/pkgbuilds/${name}";
        };
      kernelRecipe = recipe "linux-omarchy-aarch64";
      dtbsRecipe = recipe "linux-omarchy-dtbs";

      pkgbuild = dir: lib.splitString "\n" (builtins.readFile "${dir}/PKGBUILD");

      # A bash array's lines, from its name to its closing parenthesis.
      array =
        dir: name:
        let
          start = lib.lists.findFirstIndex (lib.hasPrefix "${name}=(") null (pkgbuild dir);
          rest = lib.drop start (pkgbuild dir);
          end = lib.lists.findFirstIndex (
            line: lib.hasSuffix ")" line && !lib.hasPrefix "#" (lib.trim line)
          ) null rest;
        in
        assert lib.assertMsg (start != null && end != null) "${dir}/PKGBUILD has no ${name} array";
        lib.take (end + 1) rest;

      # What prepare() applies: the source array's patches in its order, which
      # is not the order of their names, without the nvidia- ones another
      # package is built from. Checked against the folder, so a change to the
      # array's shape fails here instead of leaving patches out.
      patches =
        dir:
        let
          listed = lib.concatMap (
            line:
            let
              match = builtins.match " *([^ #{/]+\\.patch)(\\{,\\.sig})?\\)?" line;
            in
            lib.optional (match != null && !lib.hasPrefix "nvidia-" (lib.head match)) (lib.head match)
          ) (array dir "source");
          files = lib.filter (name: lib.hasSuffix ".patch" name && !lib.hasPrefix "nvidia-" name) (
            lib.attrNames (builtins.readDir dir)
          );
        in
        assert lib.assertMsg (
          lib.naturalSort listed == lib.naturalSort files
        ) "${dir}/PKGBUILD lists other patches than its folder holds";
        map (name: "${dir}/${name}") listed;

      version = lib.head (
        lib.findFirst (match: match != null) (throw "${kernelRecipe}/PKGBUILD sets no pkgver") (
          map (builtins.match "pkgver=([0-9.]+)") (pkgbuild kernelRecipe)
        )
      );

      # Omarchy's kernel locks itself down under Secure Boot, which rules out
      # hibernation. nixpkgs' kernels on the other machines have no lockdown.
      configfile =
        let
          lockdown = "CONFIG_LOCK_DOWN_IN_EFI_SECURE_BOOT";
          original = builtins.readFile "${kernelRecipe}/config.aarch64";
          unlocked = lib.replaceStrings [ "\n${lockdown}=y\n" ] [ "\n# ${lockdown} is not set\n" ] original;
        in
        assert lib.assertMsg (unlocked != original) "the recipe no longer sets ${lockdown}";
        builtins.toFile "config.aarch64" unlocked;

      kernel =
        (pkgs.linuxManualConfig {
          inherit version;
          src = pkgs.fetchurl {
            url = "mirror://kernel/linux/kernel/v${lib.versions.major version}.x/linux-${version}.tar.xz";
            # The recipe's checksum for it, the first of its sha256sums.
            sha256 = lib.head (
              builtins.match ".*'([0-9a-f]{64})'.*" (lib.head (array kernelRecipe "sha256sums"))
            );
          };
          inherit configfile;
          # The config is read from the copied recipe, not from a build.
          allowImportFromDerivation = true;
          # What nixpkgs' own kernels declare and the boot loader checks for;
          # the config builds the EFI stub.
          features.efiBootStub = true;
          kernelPatches = map (patch: {
            name = lib.removeSuffix ".patch" (baseNameOf patch);
            inherit patch;
          }) (patches kernelRecipe);
        }).overrideAttrs
          (old: {
            # As the recipe applies them: a patch that needs fuzz to apply
            # fails instead of landing somewhere else.
            patchFlags = [
              "-p1"
              "--fuzz=0"
            ];
            # As the dtbs recipe does: a patch the kernel's sources already
            # hold is skipped, one that neither applies nor is there fails.
            postPatch = (old.postPatch or "") + ''
              # The config trusts this key, so the build stops without it.
              cp ${kernelRecipe}/omarchy-modules.pem certs/omarchy-modules.pem
              for patch in ${lib.escapeShellArgs (patches dtbsRecipe)}; do
                if patch -Rp1 --fuzz=0 --dry-run -sf < "$patch" >/dev/null 2>&1; then
                  echo "Skipping $patch: the kernel's sources have it"
                  continue
                fi
                patch -Np1 --fuzz=0 < "$patch"
              done
            '';
          });
    in
    {
      boot.kernelPackages = pkgs.linuxPackagesFor kernel;
    };
}
