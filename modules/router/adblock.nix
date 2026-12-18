# DNS-level blocking. Lists are flake inputs, so the blocklist is part of the
# system closure: reproducible, reviewed in git (flake.lock), rolled back with
# the system. Blocked names (and their subdomains) get NXDOMAIN.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  bl = config.router.dns.blocklist;

  denyFile = pkgs.writeText "blocklist-deny.txt" (lib.concatLines bl.deny);
  allowFile = pkgs.writeText "blocklist-allow.txt" (lib.concatLines bl.allow);

  blocklistConf =
    pkgs.runCommand "dnsmasq-blocklist.conf"
      {
        sources = bl.sources;
        nativeBuildInputs = [ pkgs.gawk ];
      }
      ''
        cat $sources ${denyFile} \
          | tr -d '\r' | tr 'A-Z' 'a-z' \
          | awk '!/^[[:space:]]*(#|!|$)/ { sub(/^\*\./, "", $1); print $1 }' \
          | grep -E '^[a-z0-9_.-]+\.[a-z0-9-]+$' \
          | grep -vxFf ${allowFile} \
          | sort -u \
          | awk '{ print "local=/" $1 "/" }' > $out
        # Allow-listed names are resolved upstream even if a parent is blocked.
        awk 'NF { print "server=/" $1 "/#" }' ${allowFile} >> $out
        echo "blocklist: $(grep -c '^local=' $out) domains" >&2
      '';
in
{
  config = lib.mkIf bl.enable {
    services.dnsmasq.settings.conf-file = [ "${blocklistConf}" ];
  };
}
