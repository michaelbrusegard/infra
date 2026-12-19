{ runCommand, src }:
runCommand "tstack-skills" { } ''
  cp -r ${src}/skills "$out"
  chmod -R u+w "$out"
  patch -d "$out" -p1 < ${./local.patch}
''
