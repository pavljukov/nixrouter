# Secrets are encrypted in git (secrets/*.yaml) and decrypted at activation
# with the host's SSH ed25519 key converted to age. See .sops.yaml.
{
  sops = {
    defaultSopsFile = ../../secrets/router.yaml;
    age.sshKeyPaths = [ "/etc/ssh/ssh_host_ed25519_key" ];
    gnupg.sshKeyPaths = [ ];
  };
}
