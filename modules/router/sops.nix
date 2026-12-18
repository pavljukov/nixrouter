# sops-nix: секреты хранятся в git в зашифрованном виде (secrets/*.yaml)
# и расшифровываются при активации системы в /run/secrets/ (tmpfs, только
# в памяти). Ключ расшифровки хоста — его SSH ed25519 ключ, автоматически
# конвертируемый в age-ключ. Кто может расшифровать — описано в .sops.yaml.
#
# Сами секреты объявляются в модулях, которым они нужны, например
#   sops.secrets."wireguard/private-key" = { owner = "..."; };   (wireguard.nix)
{
  sops = {
    # Файл секретов по умолчанию
    defaultSopsFile = ../../secrets/router.yaml;
    # Ключ хоста, которым расшифровываются секреты
    age.sshKeyPaths = [ "/etc/ssh/ssh_host_ed25519_key" ];
    # GPG не используем
    gnupg.sshKeyPaths = [ ];
  };
}
