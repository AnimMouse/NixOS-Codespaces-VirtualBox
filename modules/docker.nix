{ config, lib, pkgs, ... }:

{
  virtualisation.docker = {
    enable = true;

    # Docker's own data-root rather than a bind mount of /var/lib/docker onto
    # /persist/docker (CLAUDE.md §8 suggests the bind mount). A bind mount needs
    # its source to exist before systemd mounts it, which is the same first-boot
    # ordering trap that /home/dev sidesteps by being a symlink. dockerd creates
    # data-root itself, long after /persist is up, so there is nothing to order.
    daemon.settings = {
      data-root = "/persist/docker";

      # IPv6 for containers on the default bridge, which is where every
      # codespace runs (the devcontainer CLI passes no --network). The VM has
      # IPv6 from VirtualBox's NAT (7.1.6 onward, by default); Docker's bridge
      # is IPv4-only unless told otherwise, so containers had none.
      #
      # A private ULA /64, translated to the VM's own address on the way out —
      # Docker does that itself for IPv6 as for IPv4 (ip6tables, on by default
      # since 27). A ULA rather than a slice of a global prefix because NAT
      # gives the VM one address, not a prefix to delegate. The 40-bit ID is
      # random, per RFC 4193; nothing outside the VM ever sees it.
      #
      # Compose-based devcontainers make their own networks, which stay
      # IPv4-only unless the compose file sets enable_ipv6.
      ipv6 = true;
      fixed-cidr-v6 = "fd38:ba4b:d276:1::/64";
    };

    autoPrune = {
      enable = true;
      dates = "weekly";
      # `docker system prune -f` on its own also deletes *stopped* containers,
      # and `codespace down` stops rather than removes them — so an untuned
      # prune silently discards a codespace that is merely idle.
      #
      # `until` does not prevent that: it matches on container *creation* time,
      # not last use, so one created a month ago and stopped last night is
      # still older than 168h and still goes. The label is the real guard —
      # every codespace container carries `codespace=<name>` from the
      # launcher's --id-label, and `codespace rm` is the only path that should
      # remove one. `until` stays, to bound dangling images and networks.
      flags = [ "--filter" "until=168h" "--filter" "label!=codespace" ];
    };
  };

  # Membership of `docker` is root-equivalent. That is acceptable here: the VM
  # has one user, who already has passwordless sudo.
  users.users.dev.extraGroups = [ "docker" ];

  environment.systemPackages = with pkgs; [
    devcontainer
    docker-compose # only needed by compose-based devcontainer.json files
  ];
}
