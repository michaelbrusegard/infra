{
  # The desktop shell speaks LocalSend itself, in its bar. The app would need
  # the same port, so only the Mac has it.
  flake.modules.nixos.localsend = {
    networking.firewall = {
      allowedTCPPorts = [ 53317 ];
      allowedUDPPorts = [ 53317 ];
    };
  };

  flake.modules.darwin.localsend = { pkgs, ... }: {
    environment.systemPackages = [ pkgs.localsend ];
  };
}
