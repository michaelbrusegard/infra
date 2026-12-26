{
  # Network printers are found over mDNS (avahi) and need no driver, so CUPS
  # lists them itself, and starts only when an app asks for a printer.
  # cups-browsed would keep it running and add queues printers advertise.
  flake.modules.nixos.printing = {
    services.printing = {
      enable = true;
      browsed.enable = false;
    };

    # Printers added by hand and their settings.
    environment.persistence."/persistent".directories = [ "/var/lib/cups" ];
  };
}
