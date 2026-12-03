{
  flake.modules.nixos.k3s = { config, ... }: {
    services.k3s = {
      enable = true;
      nodeName = config.networking.hostName;
      # Kubelet only collects images under disk pressure, so digests that no
      # container references pile up indefinitely while the node sits below the
      # threshold. Expire them by age as well; imageMaximumGCAge has no kubelet
      # flag, so it has to come through the config file.
      extraKubeletConfig = {
        # Kubelet restarts reset image age, so a long minimum blocks reclaiming cached images.
        imageMinimumGCAge = "2m";
        imageMaximumGCAge = "168h";
        imageGCHighThresholdPercent = 75;
        imageGCLowThresholdPercent = 60;
        # Graceful node shutdown, lowest priority first. Pods must unmount their
        # Mayastor volumes before the io-engine and CSI node (priority 1e9, below
        # system-critical) stop, or shutdown hangs until the 10-minute reboot
        # watchdog. This replaces gracefulNodeShutdown, which kubelet does not
        # allow alongside these groups.
        shutdownGracePeriodByPodPriority = [
          {
            priority = 0;
            shutdownGracePeriodSeconds = 120;
          }
          {
            priority = 1000000000;
            shutdownGracePeriodSeconds = 60;
          }
          {
            priority = 2000000000;
            shutdownGracePeriodSeconds = 30;
          }
        ];
      };
      extraFlags = [
        "--write-kubeconfig-mode=0644"
        "--disable-kube-proxy"
        "--disable-network-policy"
        "--flannel-backend=none"
        "--node-label=openebs.io/engine=mayastor"
      ];
      disable = [
        "traefik"
        "servicelb"
        "local-storage"
        "metrics-server"
      ];
    };

    environment.persistence."/persistent".directories = [
      "/var/lib/rancher/k3s"
      "/var/local/openebs"
    ];
  };
}
