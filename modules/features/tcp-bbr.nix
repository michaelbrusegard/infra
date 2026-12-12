{
  # Uploads to espresso cross a long, lossy path where cubic keeps each
  # connection's window small: one stream reached a sixth of what four did.
  flake.modules.nixos.tcp-bbr = {
    boot.kernelModules = [ "tcp_bbr" ];
    boot.kernel.sysctl = {
      "net.core.default_qdisc" = "fq";
      "net.ipv4.tcp_congestion_control" = "bbr";
    };
  };
}
