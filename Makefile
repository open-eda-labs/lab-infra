# Ponto de entrada único: make up | make down. Roda no WSL2 (Ubuntu com systemd), usuário comum com sudo.
# Versão do k3s: canal stable em https://update.k3s.io/v1-release/channels (conferida em 2026-11-15).
# A do Argo fica em ARGO_INSTALL_URL; as das imagens, em k8s/kustomization.yaml.
K3S_VERSION := v1.37.2+k3s1
# Baixados a cada subida e conferidos contra checksums.txt antes de qualquer execução (D-40).
K3S_INSTALL_URL := https://raw.githubusercontent.com/k3s-io/k3s/$(subst +,%2B,$(K3S_VERSION))/install.sh
ARGO_INSTALL_URL := https://github.com/argoproj/argo-workflows/releases/download/v4.1.6/install.yaml
# Sem Traefik nem servicelb: nada é exposto fora do cluster; o acesso é por port-forward.
K3S_FLAGS := server --disable traefik --disable servicelb --write-kubeconfig-mode 600

export KUBECONFIG := $(HOME)/.kube/lab-infra.yaml

.PHONY: up down

up:
	curl -sfL -o .k3s-install.sh "$(K3S_INSTALL_URL)"
	curl -sfL -o k8s/argo-install.yaml "$(ARGO_INSTALL_URL)"
	sha256sum -c checksums.txt
	k3s --version 2>/dev/null | grep -qF "$(K3S_VERSION)" || \
	  sudo env INSTALL_K3S_VERSION="$(K3S_VERSION)" INSTALL_K3S_EXEC="$(K3S_FLAGS)" sh .k3s-install.sh
	mkdir -p $(dir $(KUBECONFIG))
	sudo install -o $$(id -u) -g $$(id -g) -m 600 /etc/rancher/k3s/k3s.yaml $(KUBECONFIG)
	kubectl wait --for=condition=Ready node --all --timeout=180s
	kubectl apply -f k8s/namespaces.yaml
	# Segredos gerados aqui e nunca versionados; só criados se ainda não existem.
	kubectl -n lab get secret lab-credentials >/dev/null 2>&1 || kubectl -n lab create secret generic lab-credentials \
	  --from-literal=influx-password=$$(openssl rand -hex 16) \
	  --from-literal=influx-token=$$(openssl rand -hex 32) \
	  --from-literal=grafana-password=$$(openssl rand -hex 16)
	# MinIO: o root (minio-credentials) fica só com o Job minio-users; o adapter e a triagem usam usuários próprios, cujos pares ficam no Secret minio-users (k8s/minio-users.yaml). Faltando algum dos dois Secrets, ele nasce com par novo. A cada subida, se o par do MinIO no intake-adapter difere do par do adapter no minio-users (ou o intake-adapter falta), o intake-adapter é reescrito no lugar (replace) com esse par, mantendo o intake-secret; o intake-adapter nunca é apagado. Nunca usa apply: a anotação last-applied guardaria os valores.
	M=$$(kubectl -n lab get secret minio-credentials --ignore-not-found -o name) || exit 1; \
	W=$$(kubectl -n lab get secret minio-users --ignore-not-found -o name) || exit 1; \
	A=$$(kubectl -n lab get secret intake-adapter --ignore-not-found -o name) || exit 1; \
	S=; V=create; AK=; SK=; if [ -n "$$A" ]; then \
	  V=replace; \
	  R=$$(kubectl -n lab get secret intake-adapter -o jsonpath='{.data.intake-secret}') || exit 1; \
	  [ -n "$$R" ] || { echo "Secret intake-adapter sem a chave intake-secret: corrija à mão (README)" >&2; exit 1; }; \
	  S=$$(printf %s "$$R" | base64 -d) || exit 1; \
	  AK=$$(kubectl -n lab get secret intake-adapter -o jsonpath='{.data.minio-access-key}') || exit 1; \
	  SK=$$(kubectl -n lab get secret intake-adapter -o jsonpath='{.data.minio-secret-key}') || exit 1; \
	fi; \
	[ -n "$$M" ] || kubectl -n lab create secret generic minio-credentials \
	  --from-literal=root-user=intake --from-literal=root-password=$$(openssl rand -hex 16) || exit 1; \
	[ -n "$$W" ] || kubectl -n lab create secret generic minio-users \
	  --from-literal=adapter-access-key=intake-adapter --from-literal=adapter-secret-key=$$(openssl rand -hex 16) \
	  --from-literal=triage-access-key=alert-triage --from-literal=triage-secret-key=$$(openssl rand -hex 16) || exit 1; \
	U=$$(kubectl -n lab get secret minio-users -o jsonpath='{.data.adapter-access-key}') || exit 1; \
	P=$$(kubectl -n lab get secret minio-users -o jsonpath='{.data.adapter-secret-key}') || exit 1; \
	[ -n "$$U" ] && [ -n "$$P" ] || { echo "Secret minio-users sem adapter-access-key ou adapter-secret-key: corrija à mão (README)" >&2; exit 1; }; \
	if [ "$$AK" != "$$U" ] || [ "$$SK" != "$$P" ]; then \
	  kubectl -n lab create secret generic intake-adapter --dry-run=client -o yaml \
	    "--from-literal=intake-secret=$${S:-$$(openssl rand -hex 32)}" \
	    "--from-literal=minio-access-key=$$(printf %s "$$U" | base64 -d)" \
	    "--from-literal=minio-secret-key=$$(printf %s "$$P" | base64 -d)" | kubectl -n lab $$V -f - || exit 1; \
	fi
	# O Job minio-users é imutável e idempotente: removido aqui para rodar de novo a cada subida.
	kubectl -n lab delete job minio-users --ignore-not-found
	# Server-side: os CRDs do Argo v4 passam de 256 KiB e o apply client-side estoura a anotação last-applied.
	kubectl apply --server-side -k k8s
	# Triagem (ADR-0013): o par do usuário só-leitura no namespace argo, recriado a cada subida para seguir o minio-users (sem apply, pela anotação).
	U=$$(kubectl -n lab get secret minio-users -o jsonpath='{.data.triage-access-key}' | base64 -d) || exit 1; \
	P=$$(kubectl -n lab get secret minio-users -o jsonpath='{.data.triage-secret-key}' | base64 -d) || exit 1; \
	[ -n "$$U" ] && [ -n "$$P" ] || { echo "Secret minio-users sem triage-access-key ou triage-secret-key: corrija à mão (README)" >&2; exit 1; }; \
	kubectl -n argo delete secret alert-triage-minio --ignore-not-found && \
	kubectl -n argo create secret generic alert-triage-minio "--from-literal=access-key=$$U" "--from-literal=secret-key=$$P"
	# Ollama no Windows: o Service argo/ollama aponta para o IP do host visto do WSL2 (o mesmo do check-model.sh), que muda a cada boot.
	G=$$(ip route show default | awk '{print $$3; exit}'); [ -n "$$G" ] || { echo "sem rota padrão: não achei o IP do Windows" >&2; exit 1; }; \
	printf '{"apiVersion":"discovery.k8s.io/v1","kind":"EndpointSlice","metadata":{"name":"ollama-host","namespace":"argo","labels":{"kubernetes.io/service-name":"ollama"}},"addressType":"IPv4","ports":[{"name":"http","port":11434,"protocol":"TCP"}],"endpoints":[{"addresses":["%s"]}]}' "$$G" | kubectl apply -f -
	test "$$(kubectl -n argo get deploy argo-server -o jsonpath={.spec.replicas})" = 2 || { echo "o patch de 2 réplicas do argo-server não pegou"; exit 1; }
	for d in argo/workflow-controller argo/argo-server lab/influxdb lab/grafana lab/mlflow lab/minio; do kubectl -n $${d%%/*} rollout status deploy/$${d##*/} --timeout=300s || exit 1; done
	kubectl -n lab wait --for=condition=complete job/minio-users --timeout=600s
	@echo "intake-adapter não é esperado: a imagem ainda não foi publicada (README). Depois de publicar: kubectl -n lab rollout status deploy/intake-adapter"

down:
	if [ -x /usr/local/bin/k3s-uninstall.sh ]; then sudo /usr/local/bin/k3s-uninstall.sh; fi
	rm -f $(KUBECONFIG)
