{
  bitwarden-cli,
  coreutils,
  flock,
  jq,
  writeShellApplication,
}:
# `bw`, signed in, unlocked and up to date each time it is called, so the agent
# never handles a session key. Without BW_CREDENTIALS_DIR it is the plain CLI.
writeShellApplication {
  name = "bw";
  runtimeInputs = [
    coreutils
    flock
    jq
  ];
  text = ''
    bw=${bitwarden-cli}/bin/bw
    credentials=''${BW_CREDENTIALS_DIR:-}
    if [ -z "$credentials" ]; then
      exec "$bw" "$@"
    fi

    # What is piped in is for the command itself, such as `bw encode`.
    exec 3<&0 </dev/null
    # Unlocking ends every other session, so calls take turns. The lock is
    # held until the command that replaces this script is done.
    mkdir -p "$BITWARDENCLI_APPDATA_DIR"
    exec 4>"$BITWARDENCLI_APPDATA_DIR/lock"
    flock 4
    export BW_NOINTERACTION=true
    if [ "$("$bw" status | jq -r .status)" = unauthenticated ]; then
      "$bw" config server "$BW_SERVER" >/dev/null
      # SSO is the vault's only other way in, and it needs a person.
      BW_CLIENTID=$(<"$credentials/client-id") \
        BW_CLIENTSECRET=$(<"$credentials/client-secret") \
        "$bw" login --apikey --nointeraction >/dev/null
    fi
    BW_SESSION=$("$bw" unlock --passwordfile "$credentials/master-password" --raw)
    export BW_SESSION
    # Otherwise a login shared or taken away since goes unnoticed.
    "$bw" sync >/dev/null
    exec "$bw" "$@" <&3 3<&-
  '';
}
