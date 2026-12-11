# WSL2

O k3s precisa de systemd. Ele se liga dentro da distribuição, em `/etc/wsl.conf` (não no `.wslconfig` do Windows):

```ini
[boot]
systemd=true
```

Depois rode `wsl --shutdown` no Windows e abra o WSL2 de novo. `systemctl is-system-running` deve responder.

DNS e cgroup v2: ponha as duas linhas em `%UserProfile%\.wslconfig` e rode `wsl --shutdown`:

```ini
[wsl2]
dnsTunneling=false
kernelCommandLine=cgroup_no_v1=all
```

cgroup v2: o WSL 2.4 sobe em cgroup v1 (`stat -fc %T /sys/fs/cgroup` responde `tmpfs`), e o kubelet do k3s v1.37 se recusa: `kubelet is configured to not run on a host using cgroup v1`. O k3s fica reiniciando e o `make up` para em `connection refused` na porta 6443 (ultrabook, 2026-12-11). Com a linha, a resposta passa a ser `cgroup2fs`.

`kubectl`: com a integração WSL do Docker Desktop ligada, `/usr/local/bin/kubectl` é o do Docker Desktop (v1.32 no ultrabook), e o instalador do k3s não o substitui. Use o do k3s, da mesma versão do servidor: `ln -sfn /usr/local/bin/k3s ~/.local/bin/kubectl`.

Com o túnel ligado (padrão do WSL 2.4, `nameserver 10.255.255.254` no `/etc/resolv.conf`), o resolver próprio do Go falhou em toda consulta no ultrabook (2026-12-11): `lookup api.github.com on 10.255.255.254:53: no such host` no `gh`, enquanto `curl` e `getent` (glibc) resolviam. O mesmo vale para `go`, k3s, containerd e `kubectl`. Desligado, o WSL2 usa o DNS do Windows pela rede NAT (o `nameserver` passa a ser o gateway da VM). Teste: `GODEBUG=netdns=go gh api user --jq .login` responde.

Memória: fique com o padrão do WSL2 (metade da RAM da máquina para a VM). Só ponha `memory=` no `%UserProfile%\.wslconfig` se o `footprint.sh` mostrar que a VM ou o Windows ficaram sem folga.

Não use `networkingMode=mirrored`: o `check-model.sh` descobre o Windows pelo gateway da VM (rede NAT, o padrão), e a rede NAT mantém a porta 6443 do k3s fora da LAN. Se precisar do modo espelhado, defina `MODEL_URL` e revise a exposição das portas.

Origem: D-16, D-17 e R-26 do Plano Mestre. O comportamento do WSL2 descrito aqui vem da documentação da Microsoft e não foi reconferido nesta sessão.
