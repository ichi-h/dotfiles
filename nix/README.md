# Nix and NixOS

## Usage

```sh
cp .envrc.example .envrc
vim .envrc # edit this

# if you edited .envrc, run the following:
direnv allow
sudo direnv allow # to reference environment variables during NixOS rebuilds.
```

```sh
# Home Manager
nix run nixpkgs#home-manager -- switch --flake .#(environment) --impure

# Rebuild NixOS
sudo direnv exec . nixos-rebuild switch --flake .#(environment) --impure

# Rebuild nix-darwin
sudo direnv exec . nix run nix-darwin/master#darwin-rebuild -- switch --flake .#(environment) --impure
```

## Power control over SSH (NixOS)

`yomogi`, `tokiwa`, and `hanaakari` have a dedicated `powerctl` account that accepts only `poweroff`, `suspend`, and `reboot` over SSH, without a sudo password. The account has no interactive shell or SSH forwarding.

The existing Ed25519 public key is already registered as `publicKey` in [`modules/base/power-control.nix`](modules/base/power-control.nix). No new key or `.envrc` entry is needed for `powerctl`. Apply the NixOS configuration on each host using the rebuild command above.

On the client, add these aliases to `~/.ssh/config`. Replace `~/.ssh/powerctl` with the path to the existing **private key** that matches the registered public key. Keep the private key on the client.

```sshconfig
Host yomogi-power
    HostName 100.x.y.z
    User powerctl
    Port 48195
    IdentityFile ~/.ssh/powerctl
    IdentitiesOnly yes
    RequestTTY no

Host tokiwa-power
    HostName 100.x.y.z
    User powerctl
    Port 48195
    IdentityFile ~/.ssh/powerctl
    IdentitiesOnly yes
    RequestTTY no

Host hanaakari-power
    HostName 100.x.y.z
    User powerctl
    Port 48195
    IdentityFile ~/.ssh/powerctl
    IdentitiesOnly yes
    RequestTTY no
```

Then pass the desired action as the SSH command. These commands perform the action immediately; suspend requires host support.

```sh
ssh yomogi-power poweroff
ssh tokiwa-power suspend
ssh hanaakari-power reboot
```

To check access without changing host power state, send `status` instead: SSH should authenticate, then the command should be rejected with `Allowed commands: poweroff, suspend, reboot`. Avoid setting `RemoteCommand` to a power action: SSH would perform it just by connecting.

## Why not use sops-nix, agenix and so on?

This project tolerates being **impure** and manages secret information using `.envrc`.  
When calling environment variables in Nix expressions, if an empty string is obtained, an exception is thrown. This allow the user to detect missing environment variable configurations in advance.

```nix
let
  getEnvWrapper = { key, default ? null }:
    let
      value = builtins.getEnv key;
    in
      if value == "" then
        if default != null then
          default
        else
          throw "`${key}` is empty, or you are running in pure mode."
      else
        value;
in
{
  secrets = {
    secret-1 = getEnvWrapper { key = "SECRET_1"; };
    secret-2 = getEnvWrapper { key = "SECRET_2"; };
    secret-3 = getEnvWrapper { key = "SECRET_3"; };
    # ...
  };
}
```

Why have I adopted such a mechanism?

In NixOS, methods using sops-nix or agenix are standard approach to managing secret information.  
For example, when using sops-nix, you first include encrypted secret information in your commit. During `nixos-build` execution, sops-nix decrypts the encrypted files onto the host disk. This allows you to treat the path to the decrypted file as `config.sops.secrets.xxxxx.path` within Nix expressions.
If you want to use decrypted values on the host, write shell scripts like `export SECRET_VALUE=(cat ${config.sops.secrets.xxxxx.path})` in Nix expressions. By doing this, you can call them as environment variables on your shell.  
On the other hand, agenix retrieves encrypted information from a private repository and decrypts it. this allows you to handle the file paths of them on the disk using Nix expressions.
This way, flakes can ensure security while maintaining purity.

However, when choosing the above approach, what can be handled **in Nix expressions** is merely the **path of the decrypted file**, not the **decrypted value** itself. If you want to handle decrypted values in Nix expressions, you need to reveal those values in advance and ensure purity, but this defeats the purpose.

If we follow Bertrand Meyer's _external quality factors_ from _Object-Oriented Software Construction_, we can consider that purity in NixOS is established at the benefits such as _Reusability_, _Portability_, and _Repairability_, but at the cost of sacrificing _Extendibility_ and _Integrity_ (which he doesn't mention, but I understand this as one of the evaluation criteria for security).  
In other words, by making the OS declarative and pure, it becomes easy to reuse common configurations across hosts and migrate identical environments to different hardware with very high precision. Even if troubles occur, environment rollbacks can be performed easily. Wonderful!  
However, to ensure purity, even minor additions or changes to packages become cumbersome, and everything—including confidential information—must be explicitly declared in some form. While countermeasures are indeed provided and theoretically may not pose security problems, you'll surely agree this is more troublesome than **normal** management (of course, if we ignore the drawbacks of impurity).

Ultimately, these problems stem from the purity of NixOS and Nix expressions. So what should I do?  
I decided to do this. In other words, **I gave up on purity**.

Wait a minute! Wouldn't that eliminate the appeal of NixOS?  
Yes, that opinion is correct, but it doesn't mean that the appeal of NixOS would be **completely** lost.  
Certainly, if I allow impurity, I can't predict what might happen. However, if we minimize the impure portion and understand its scope precisely, it is possible to obtain the desired output with accuracy nearly indistinguishable from that of a reference-transparent function, with only a slight amount of care.  
To that end, this project aggregates impure methods within `/impurelibs` and allow the user can call it by `impurelibs.xxx`. This also includes the Nix expression for managing the secrets introduced at the beginning.  
Of course, it's not as robust as pure mechanisms, but at least there's only one place that needs careful management, and the calling side can understand that it's impure, making it a better management approach than letting things become lawless.
