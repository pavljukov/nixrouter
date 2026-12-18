# Параметры ядра: маршрутизация пакетов и сетевой hardening.
{
  boot.kernel.sysctl = {
    # --- Маршрутизация: пересылать пакеты между интерфейсами ---
    "net.ipv4.conf.all.forwarding" = 1;
    "net.ipv6.conf.all.forwarding" = 1;

    # Проверку обратного пути (anti-spoofing) делает nftables в «мягком»
    # режиме (nftables.nix). Строгий rp_filter ядра ломает PBR и
    # асимметричную маршрутизацию, поэтому выключен.
    "net.ipv4.conf.all.rp_filter" = 0;
    "net.ipv4.conf.default.rp_filter" = 0;

    # --- Hardening ---
    # Не принимать ICMP redirect (подмена маршрутов)
    "net.ipv4.conf.all.accept_redirects" = 0;
    "net.ipv4.conf.default.accept_redirects" = 0;
    "net.ipv6.conf.all.accept_redirects" = 0;
    "net.ipv6.conf.default.accept_redirects" = 0;
    # И не отправлять их
    "net.ipv4.conf.all.send_redirects" = 0;
    "net.ipv4.conf.default.send_redirects" = 0;
    # Не принимать пакеты с source routing
    "net.ipv4.conf.all.accept_source_route" = 0;
    "net.ipv6.conf.all.accept_source_route" = 0;
    # Логировать пакеты с невозможными адресами источника
    "net.ipv4.conf.all.log_martians" = 1;
    # Игнорировать ping на broadcast (smurf-атаки)
    "net.ipv4.icmp_echo_ignore_broadcasts" = 1;
    # Защита от SYN-flood
    "net.ipv4.tcp_syncookies" = 1;

    # --- Производительность ---
    # Очередь fq + BBR: меньше задержки и лучше пропускная способность
    # для соединений самого роутера
    "net.core.default_qdisc" = "fq";
    "net.ipv4.tcp_congestion_control" = "bbr";
    # Больше записей в таблице соединений (NAT для многих клиентов)
    "net.netfilter.nf_conntrack_max" = 262144;
  };

  # Модули нужны до применения sysctl выше
  boot.kernelModules = [
    "tcp_bbr"
    "nf_conntrack"
  ];
}
