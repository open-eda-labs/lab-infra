# lab-infra

Laboratório como código (etapa P2): k3s de nó único dentro do WSL2, Argo Workflows, InfluxDB, Grafana e MLflow. O modelo (Ollama) roda no Windows, fora do cluster, e é alcançado por HTTP (D-16).

## Estado

Escrito e validado só estaticamente (yamllint, shellcheck, kubeconform). **Nunca foi executado**: ver "O que não foi testado". Etapa do plano: P2. Decisões relacionadas: D-16, D-17, D-23, D-32, D-34, D-40.

## Pré-requisitos

- Windows 11 com WSL2 e uma distribuição Ubuntu com systemd ligado em `/etc/wsl.conf`, como em [wslconfig.md](wslconfig.md).
- No WSL2: `make`, `curl`, `openssl` e `sudo`.
- Ollama no Windows com `OLLAMA_HOST=0.0.0.0`, `OLLAMA_CONTEXT_LENGTH` definido (8192 a 16384; o padrão de 4k trunca o prompt, R-16) e o firewall do Windows liberando a porta 11434 para a rede do WSL2.
- Modelo padrão do laboratório: `ollama pull qwen3:4b` (ADR-0004). Outro modelo: variável `MODEL` no `check-model.sh`.
- Driver NVIDIA do Windows (traz o `nvidia-smi` ao WSL2).

## Subir e derrubar

```sh
make up      # instala o k3s pinado (se preciso), cria os segredos, aplica os manifests e espera tudo ficar pronto
make down    # desinstala o k3s e apaga TUDO, inclusive os volumes (InfluxDB, Grafana, MLflow)
```

`make up` é idempotente: reexecutar não troca versão nem segredos. Depois, `export KUBECONFIG=~/.kube/lab-infra.yaml`. Nada é exposto: acesso por port-forward.

```sh
kubectl -n argo port-forward svc/argo-server 2746:2746    # https://localhost:2746
kubectl -n lab port-forward svc/grafana 3000:3000         # usuário admin
kubectl -n lab port-forward svc/mlflow 5000:5000
kubectl -n lab port-forward svc/influxdb 8086:8086        # usuário admin, org lab, bucket replay
kubectl -n lab get secret lab-credentials -o jsonpath='{.data.grafana-password}' | base64 -d   # também influx-password e influx-token
```

## Versões pinadas

Pinadas em `Makefile` (k3s e Argo, baixados e conferidos por `sha256` contra `checksums.txt` antes de rodar) e `k8s/kustomization.yaml` (imagens). Consulta feita em 2026-11-15; a página de releases do GitHub estava bloqueada nesta sessão (HTTP 403), então onde a fonte é um registry, a versão é "a mais nova tag estável no registry", não "a release anunciada".

| Peça | Versão | Origem | Situação |
| --- | --- | --- | --- |
| k3s | v1.37.2+k3s1 | https://update.k3s.io/v1-release/channels (canal stable) | conferida em 2026-11-15; o arquivo da release no GitHub não foi acessado |
| Argo Workflows | v4.1.6 (manifesto `install.yaml` da release) | tag no registry https://quay.io/api/v1/repository/argoproj/workflow-controller/tag/ (v4.1.6, de 22/10/2026, a mais nova da linha 4.1; a v4.0.15 é da linha anterior) | tag conferida; a URL do `install.yaml` no GitHub **não foi conferida** |
| InfluxDB OSS | 2.9.1 | https://hub.docker.com/v2/repositories/library/influxdb/tags | conferida em 2026-11-15; digest conferido no registry |
| Grafana OSS | 13.0.2 (`grafana/grafana-oss`) | https://hub.docker.com/v2/repositories/grafana/grafana-oss/tags | conferida em 2026-11-15; digest conferido no registry |
| MLflow | v3.18.0 (`ghcr.io/mlflow/mlflow`) | https://pypi.org/pypi/mlflow/json (3.18.0, de 03/11/2026) e o manifesto da imagem em ghcr.io | conferida em 2026-11-15 |
| MinIO e mc (imagem própria `ghcr.io/open-eda-labs/minio`, também no Job `minio-users`) | MinIO `RELEASE.2025-10-15T17-29-55Z` (commit `9e49d5e7`), mc `RELEASE.2025-08-13T08-35-41Z` (commit `7394ce0d`), construídos do código-fonte em `images/minio` (ADR-0014) | tags e commits lidos no GitHub da MinIO (`git ls-remote`) em 2026-12-09; a MinIO não publica mais imagem da edição comunitária (quay.io/minio/* pede login, `minio/minio` não existe no Docker Hub, dl.min.io responde 410) | imagem construída e testada nesta sessão (servidor, Job `minio-users` e permissões); **pendente: publicar** com a tag git `minio-RELEASE.2025-10-15T17-29-55Z` (`.github/workflows/release.yml`) e fixar o digest em `k8s/kustomization.yaml` |
| intake-adapter | tag `pendente` (`ghcr.io/open-eda-labs/intake-adapter`) | repositório `intake-adapter` | **pendente: imagem não publicada** (o CI só builda); sem digest |
| curl (só no `check-model.sh`) | 8.23.0 | https://hub.docker.com/v2/repositories/curlimages/curl/tags | conferida em 2026-11-15; digest conferido |
| kubeconform (só no CI) | v0.8.0 | https://proxy.golang.org/github.com/yannh/kubeconform/@latest | conferida em 2026-11-15 |

Compatibilidade do Argo v4.1.6 e das imagens com o Kubernetes 1.37 do k3s: não conferida.

## O que cada peça faz

| Peça | Papel |
| --- | --- |
| k3s | Kubernetes de nó único no WSL2, sem Traefik nem servicelb (nada exposto) |
| Argo Workflows | Executa os workflows dos próximos passos; Argo Server com 2 réplicas e ClusterIP (R-08: nunca expor) |
| InfluxDB OSS 2.x | Séries do replay (D-34); bucket `replay` na org `lab` |
| Grafana OSS | Painéis do laboratório, com o datasource do InfluxDB (Flux) provisionado |
| MLflow | Rastreio e avaliação (D-32); SQLite e artefatos em volume; sem autenticação, por isso só ClusterIP e port-forward, nunca exposto fora do cluster; dado D3 nunca vai para lá (D-42); não é trilha de auditoria |
| MinIO | Guarda o payload bruto dos alertas no bucket `alert-payloads` (criado pelo Job `minio-users`); 1 pod, volume de 5 Gi, só ClusterIP, HTTP sem TLS |
| intake-adapter | Recebe o webhook do Grafana (`POST /v1/grafana`, só de pods do Grafana), grava o payload no MinIO e submete o WorkflowTemplate `alert-triage` no Argo Server por gRPC; RBAC mínimo no `argo` (criar `workflows`, ler `workflowtemplates`); kill switch por arquivo |
| `check-model.sh` | De um pod efêmero, chama `/v1/chat/completions` do modelo (R-26, Q-10) |
| `footprint.sh` | Mede RAM e VRAM e grava `footprint.md` com a data |

Segredos: `make up` gera as senhas e o token com `openssl rand` e cria o Secret `lab-credentials`; nada disso entra no Git. Volumes: `local-path` do k3s (StorageClass padrão).

Não incluídos (opcionais de P2, fora do caminho mínimo): LiteLLM, Postgres, OTel Collector e Tailscale para o desktop.

## MinIO e intake-adapter

O `make up` cria os Secrets `minio-credentials` (root), `minio-users` (pares dos dois usuários) e `intake-adapter` se ainda não existem (valores com `openssl rand`, nunca no Git). O root só é usado pelo Job `minio-users` (`k8s/minio-users.yaml`), que roda a cada subida, cria o bucket `alert-payloads` se faltar e cria ou atualiza dois usuários com o mínimo:

| Usuário | Policy | Pode |
| --- | --- | --- |
| `intake-adapter` | `alert-payloads-put` | `PutObject` em `alert-payloads/*`; não lê, não lista, não apaga |
| `alert-triage` | `alert-payloads-get-events` | `GetObject` em `alert-payloads/events/*`; não lê o corpo bruto (`grafana/`), não grava, não lista |

A cada subida, se o par do MinIO no `intake-adapter` difere do par do adapter no `minio-users`, o `intake-adapter` é reescrito no lugar com esse par, mantendo o `intake-secret`. Se o `intake-adapter` existe sem a chave `intake-secret`, ou o `minio-users` está sem alguma das chaves, o `make up` para com erro. Os comandos manuais abaixo são a referência do formato (use-os para recriar ou rotacionar; depois, `make up` de novo):

```sh
kubectl -n lab create secret generic minio-credentials --from-literal=root-user=intake --from-literal=root-password="$(openssl rand -hex 16)"
kubectl -n lab create secret generic minio-users --from-literal=adapter-access-key=intake-adapter --from-literal=adapter-secret-key="$(openssl rand -hex 16)" --from-literal=triage-access-key=alert-triage --from-literal=triage-secret-key="$(openssl rand -hex 16)"
```

O script do Job foi testado contra um MinIO local compilado do código-fonte (o projeto não distribui mais binários, HTTP 410 em `dl.min.io`): as duas policies, idempotência (duas execuções), rotação de senha, e os clientes reais (`minio-go` do adapter grava; o cliente Python da triagem lê `events/` e é negado em `grafana/`). O `mc` vem da mesma imagem própria; a tag `RELEASE.2025-08-13T08-35-41Z` foi conferida de novo no git da MinIO em 2026-12-10 e aponta para o commit `7394ce0d` do `Dockerfile`.

`intake-secret` é o segredo HMAC do contact point de webhook do Grafana: configure o mesmo valor lá. O token do Argo vem do Secret `intake-adapter-argo-token` (tipo service-account-token, preenchido pelo k3s), sem passo manual.

Kill switch: o arquivo `kill` no ConfigMap `intake-flags`; ausente = desligado. Armar: `kubectl -n lab patch cm intake-flags --type merge -p '{"data":{"kill":"1"}}'` (propaga em até ~1 min). Desarmar: `kubectl -n lab patch cm intake-flags --type json -p '[{"op":"remove","path":"/data/kill"}]'`.

Atalhos registrados nos manifests (`shortcut:`): `INTAKE_ARGO_INSECURE=true` porque o certificado do Argo Server é autoassinado no laboratório; token de ServiceAccount sem expiração; MinIO sem TLS nem NetworkPolicy própria.

Sem imagem publicada do `intake-adapter`, o Deployment fica em `ImagePullBackOff` e o `make up` não o espera (só o `minio`; imprime um aviso): publique e troque `newTag` e `digest` em `k8s/kustomization.yaml`. Nada disso foi aplicado em cluster. Validado só com kubeconform (`-strict`, Kubernetes 1.37.2) em `minio.yaml` e `intake-adapter.yaml`; `kubectl` não existe na sessão; o `kustomize build k8s` (kustomize v5.7.1, com o `argo-install.yaml` conferido pelo `checksums.txt`) renderizou 51 recursos em 2026-12-09, com os `images:` aplicados e `kubeconform -strict` sem erro (8 CRDs pulados). Não verificado: o modo de autenticação client do Argo Server aceitar o token de ServiceAccount e o RBAC mínimo bastar para `SubmitWorkflow`; o UID 65532 casar com a imagem do adapter; a política de rede em cluster.

## Triagem (alert-triage)

O `make up` prepara o namespace `argo` para o `WorkflowTemplate` `alert-triage` do agent-workflows (ADR-0013):

- Secret `alert-triage-minio` (`access-key`, `secret-key`), com o par do usuário só-leitura `alert-triage` do `minio-users`, recriado a cada subida. Os passos leem o evento normalizado em `minio.lab.svc:9000`.
- Service `ollama` (`ollama.argo.svc:11434`), sem seletor, e o EndpointSlice `ollama-host` com o IP do Windows visto do WSL2, reescrito a cada subida.
- Saída dos pods de Workflow para o MinIO (9000) e para a porta 11434 (`k8s/networkpolicy.yaml`).

Ficam à mão, no namespace `argo`, a partir do agent-workflows: `kubectl -n argo apply -f workflows/rbac.yaml -f workflows/alert-triage.yaml`, o Secret `slack-webhook` (`url`, o incoming webhook) e, se o modelo pedir chave, `alert-triage-model` (`key`). Nada disso rodou em cluster; os manifests novos só passaram por parse de YAML (kubeconform não estava disponível nesta sessão).

## Demo-service e InfluxDB

O demo-service envia métricas com `INFLUX_URL=http://influxdb.lab.svc:8086/api/v2/write?org=lab&bucket=replay&precision=ms` e `INFLUX_TOKEN` igual à chave `influx-token` do Secret `lab-credentials` (de fora do cluster, use um port-forward e `127.0.0.1`). O envio com token está coberto por teste no demo-service; a escrita contra o InfluxDB real nunca foi executada.

## Rede dos Workflows

`k8s/networkpolicy.yaml` vale para todo pod de Workflow do Argo: nenhuma entrada; saída só para DNS, HTTPS, a API do cluster, o MinIO e a porta 11434 do Ollama (qualquer destino, porque o IP do Windows muda a cada boot). `NetworkPolicy` não filtra por nome de domínio, então restringir a saída a Maven Central e OSV exige um proxy de saída ou outro CNI; isso não está feito. O efeito da política nunca foi observado em cluster.

Em VM aninhada (k3d, alguns WSL2), a VXLAN do flannel pode falhar com `operation not supported`; uma revisão externa precisou de `--flannel-backend=host-gw`. Se os pods não se alcançarem, acrescente essa opção a `K3S_FLAGS` no `Makefile`.

## O que não foi testado

Tudo o que roda. Não havia cluster, Windows nem GPU. Validado só de forma estática: yamllint, shellcheck, `bash -n` e kubeconform nos manifests locais (o `install.yaml` do Argo foi baixado e renderizado pelo kustomize em 2026-11-17, mas nunca aplicado, porque o GitHub estava bloqueado). Em particular, nunca rodaram:

- `make up` e `make down`, a instalação do k3s e as flags escolhidas;
- o Argo Server com 2 réplicas no cluster (o patch foi conferido por `kubectl kustomize` contra o `install.yaml` real da v4.1.6: o Deployment `argo-server` sai com `replicas: 2`; a subida das duas réplicas nunca foi observada);
- a subida das três imagens com UID fixo e sem privilégios (o namespace `lab` exige Pod Security `restricted`): se um pod entrar em crashloop, comece por aí;
- `MLFLOW_SERVER_ALLOWED_HOSTS` (nome da variável lido no código do MLflow 3.18.0; o efeito não foi observado);
- o datasource do Grafana lendo `$INFLUX_TOKEN` do ambiente;
- `check-model.sh`, a descoberta do Windows pelo gateway do WSL2 e a regra de firewall;
- `footprint.sh`, incluindo a leitura de RAM do Windows por `powershell.exe`;
- a afirmação de que a rede NAT do WSL2 mantém a porta 6443 do k3s fora da LAN.

## Gate G-P2 (Plano Mestre, P2)

Rode `make up`, deixe a stack ociosa com o modelo carregado e marque cada item com a evidência (`footprint.md`, saída do `check-model.sh`).

- [ ] RAM total da máquina com a stack ociosa: até 21 GB (`footprint.sh`; acima disso, cortar os itens opcionais).
- [ ] Pod no k3s alcança o modelo: `./check-model.sh` termina com "RESPONDEU (HTTP 200)" (sem rota: servidor de modelo dentro do WSL2, Q-10).
- [ ] VRAM: `nvidia-smi` mostra o modelo inteiro na GPU e `size_vram` igual a `size` em `/api/ps`; qualquer offload para CPU fica registrado (R-16).
- [ ] Reprodução limpa: `make down && make up` refaz tudo (D-40).

Plano: [Plano Mestre](https://github.com/open-eda-labs/open-eda-labs.github.io/blob/main/docs/PLANO_MESTRE.md). Regras da organização: [perfil da org](https://github.com/open-eda-labs).
