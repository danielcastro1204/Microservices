# ---- Build stage ----
FROM golang:1.21-alpine AS builder

RUN apk add --no-cache git

WORKDIR /app

# Copiar fuentes (incluye go.mod con versiones pinneadas)
COPY . .

# GOTOOLCHAIN=local: no intenta actualizar el toolchain de Go.
# GONOSUMDB=* GONOSUMCHECK=*: omite verificación de checksums contra sumdb externo.
# GOFLAGS=-mod=mod: permite crear/actualizar go.sum sin necesitarlo pre-existente.
# go get fuerza las versiones exactas del go.mod; go build compila sin intentar actualizar.
RUN GOTOOLCHAIN=local GONOSUMDB=* GONOSUMCHECK=* GOFLAGS="-mod=mod" \
    go get ./... && \
    CGO_ENABLED=0 GOOS=linux GOTOOLCHAIN=local GONOSUMDB=* GONOSUMCHECK=* \
    go build -a -installsuffix cgo -o auth-api .

# ---- Runtime stage ----
FROM alpine:3.18

RUN apk --no-cache add ca-certificates tzdata

WORKDIR /app
COPY --from=builder /app/auth-api .

EXPOSE 8000

CMD ["./auth-api"]
