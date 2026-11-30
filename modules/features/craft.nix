{
  flake.modules.homeManager.craft =
    {
      config,
      lib,
      pkgs,
      homePersistenceRoot ? null,
      ...
    }:
    let
      inherit (pkgs.stdenv.hostPlatform) isDarwin;
      onLinux = pkgs.stdenv.hostPlatform.isLinux;
      enable = onLinux || isDarwin;

      apps = {
        deckcraft = "DeckCraft";
        designcraft = "DesignCraft";
        effectcraft = "EffectCraft";
        filmcraft = "FilmCraft";
        gridcraft = "GridCraft";
        lightcraft = "LightCraft";
        pdfcraft = "PdfCraft";
        photocraft = "PhotoCraft";
        solidcraft = "SolidCraft";
        soundcraft = "SoundCraft";
        vectorcraft = "VectorCraft";
        wordcraft = "WordCraft";
      };
      cli = app: if isDarwin then pkgs."${app}-cli" else pkgs.${app};

      # TODO: drop once https://github.com/storytold/vectorcraft/releases/tag/v0.25.0
      # is back. The cask moved to 0.25.0 after upstream pulled that release.
      vectorcraft024 = pkgs.brewCasks.vectorcraft.overrideAttrs {
        version = "0.24.1";
        src = pkgs.fetchurl {
          url = "https://github.com/storytold/vectorcraft/releases/download/v0.24.1/vectorcraft-0.24.1-macos-universal.dmg";
          sha256 = "8dee5996b0d95fc0a8bc8b9d95cac24834a623cb08036a0cea8bb6c0e974caad";
        };
      };
      cask =
        app:
        if app == "vectorcraft" && pkgs.brewCasks.vectorcraft.version == "0.25.0" then
          vectorcraft024
        else
          pkgs.brewCasks.${app};

      # The gateway reads this list before every call and serves only the
      # apps in it; agents keep one small entry and the apps stay out of
      # context until asked for.
      gatewayApps = pkgs.writeText "artcraft-mcp-apps.json" (
        builtins.toJSON {
          version = 1;
          apps =
            lib.mapAttrsToList (id: name: {
              inherit id name;
              command = "${cli id}/bin/${id}-cli";
              args = [ "mcp" ];
            }) apps
            ++ [
              {
                id = "blender";
                name = "Blender";
                command = lib.getExe pkgs.blender-mcp;
                args = [ ];
              }
            ];
        }
      );

      gatewayConfig =
        if isDarwin then
          "${config.home.homeDirectory}/Library/Application Support/ArtCraft/mcp"
        else
          "${config.xdg.configHome}/ArtCraft/mcp";

      # Blender's server talks to an add-on inside the running Blender. The
      # add-on reads its settings from the saved preferences, so it has to be
      # enabled there, and only once the extension repositories are loaded.
      blender = if isDarwin then pkgs.brewCasks.blender else pkgs.blender;
      blenderConfig =
        (if isDarwin then "Library/Application Support/Blender" else ".config/blender")
        + "/${lib.versions.majorMinor blender.version}";
      enableBlenderAddon = pkgs.writeText "enable_mcp.py" ''
        import addon_utils
        import bpy


        def enable():
            bpy.context.preferences.system.use_online_access = True
            addon_utils.enable("bl_ext.user_default.mcp", default_set=True)


        def register():
            bpy.app.timers.register(enable, first_interval=0)


        def unregister():
            pass
      '';
    in
    lib.mkIf enable {
      home = {
        file = {
          "${blenderConfig}/extensions/user_default/mcp".source = pkgs.blender-mcp.addon;
          "${blenderConfig}/scripts/startup/enable_mcp.py".source = enableBlenderAddon;
          "${gatewayConfig}/apps.json".source = gatewayApps;
        };

        packages = [
          pkgs.craft-ai-mcp
        ]
        ++ lib.mapAttrsToList (app: _: cli app) apps
        ++ lib.optionals isDarwin (lib.mapAttrsToList (app: _: cask app) apps);
      }
      // lib.optionalAttrs (homePersistenceRoot != null) {
        persistence.${homePersistenceRoot}.directories = [
          ".config/ArtCraft"
        ]
        ++ lib.concatMap (app: [
          ".config/${app}"
          ".local/share/${app}"
        ]) (lib.attrNames apps);
      };

      agents.mcpServers.apps = {
        command = lib.getExe pkgs.craft-ai-mcp;
        args = [ "--stdio" ];
      };
    };
}
