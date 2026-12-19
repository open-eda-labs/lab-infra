# MinIO e mc do laboratório numa imagem só, construída do código-fonte (ADR-0014): a MinIO deixou de publicar imagem e binário da edição comunitária
# (quay.io/minio/* pede login, minio/minio não existe mais no Docker Hub, dl.min.io responde 410; conferido em 2026-12-09). Versões pinadas pelo commit da tag (D-40).
# Bases fixadas por digest do índice multi-arquitetura (Docker Hub, 2026-12-09); o golang é o mesmo do agent-workflows.
FROM golang:1.27.4-bookworm@sha256:4fa7c968ba93f1635670522dbb01a2c78150443e1385746924566079f36570ea AS build
ARG MINIO_TAG=RELEASE.2025-10-15T17-29-55Z
ARG MINIO_COMMIT=9e49d5e7a648f00e26f2246f4dc28e6b07f8c84a
ARG MC_TAG=RELEASE.2025-08-13T08-35-41Z
ARG MC_COMMIT=7394ce0dd2a80935aded936b09fa12cbb3cb8096
ENV CGO_ENABLED=0 GOBIN=/out GOFLAGS=-trimpath
RUN go install -ldflags "-s -w -X github.com/minio/minio/cmd.ReleaseTag=$MINIO_TAG -X github.com/minio/minio/cmd.CommitID=$MINIO_COMMIT" github.com/minio/minio@$MINIO_COMMIT \
    && go install -ldflags "-s -w -X github.com/minio/mc/cmd.ReleaseTag=$MC_TAG -X github.com/minio/mc/cmd.CommitID=$MC_COMMIT" github.com/minio/mc@$MC_COMMIT

# Base com shell: o Job minio-users roda `sh users.sh` com o mc.
FROM debian:12.12-slim@sha256:d5d3f9c23164ea16f31852f95bd5959aad1c5e854332fe00f7b3a20fcc9f635c
COPY --from=build /out/minio /out/mc /usr/local/bin/
USER 1000:1000
ENTRYPOINT ["minio"]
