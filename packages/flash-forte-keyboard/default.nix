{ pkgs, asus-proart-p16 }:
pkgs.writeShellApplication {
  name = "flash-forte-keyboard";
  runtimeInputs = [ pkgs.python3 ];
  text = ''
    exec python3 -I ${../../keyboards/asus-proart-p16/host/flash.py} --elf ${asus-proart-p16}/asus-proart-p16.elf "$@"
  '';
  meta = {
    description = "Write QMK to the ASUS ProArt P16's keyboard controller through its factory recovery, or roll back to stock";
    platforms = [ "x86_64-linux" ];
  };
}
