{
  pkgs,
  asus-proart-p16,
}:
asus-proart-p16.overrideAttrs (old: {
  name = "asus-proart-p16-tests";

  nativeBuildInputs = old.nativeBuildInputs ++ [
    pkgs.perl
    pkgs.gawk
  ];

  # The same build, then the checks against its ELF and stack-usage files.
  postBuild = ''
    bash ${../../keyboards/tests/asus-proart-p16}/test.sh .build/asus-proart-p16.elf .build/obj_asus-proart-p16 "$PWD" \
      ${../../keyboards/asus-proart-p16/host/flash.py}
  '';

  installPhase = ''
    touch $out
  '';

  meta = old.meta // {
    description = "Offline tests of the ASUS ProArt P16 keyboard firmware: USB transport, ELF layout, gate and watchdog in the simulator, key transcript, and the flash tool";
  };
})
