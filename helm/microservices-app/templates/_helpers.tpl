{{/*
=============================================================================
_helpers.tpl — Funciones reutilizables del Chart microservices-app
=============================================================================
*/}}

{{/*
Nombre del chart
*/}}
{{- define "microservices-app.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Nombre completo del release (release + chart, o override)
*/}}
{{- define "microservices-app.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if contains $name .Release.Name }}
{{- .Release.Name | trunc 63 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name $name | trunc 63 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Labels comunes para todos los recursos
*/}}
{{- define "microservices-app.labels" -}}
helm.sh/chart: {{ include "microservices-app.chart" . }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
app.kubernetes.io/instance: {{ .Release.Name }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}

{{/*
Chart label (nombre + versión)
*/}}
{{- define "microservices-app.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Selector labels para un componente dado
Uso: {{ include "microservices-app.selectorLabels" (dict "app" "auth-api" "ctx" .) }}
*/}}
{{- define "microservices-app.selectorLabels" -}}
app: {{ .app }}
app.kubernetes.io/instance: {{ .ctx.Release.Name }}
{{- end }}

{{/*
Estrategia RollingUpdate estándar usando los valores del chart
*/}}
{{- define "microservices-app.rollingUpdate" -}}
type: RollingUpdate
rollingUpdate:
  maxSurge: {{ .Values.rollingUpdate.maxSurge }}
  maxUnavailable: {{ .Values.rollingUpdate.maxUnavailable }}
{{- end }}

{{/*
Namespace front
*/}}
{{- define "microservices-app.ns.front" -}}
{{ .Values.namespaces.front }}
{{- end }}

{{/*
Namespace back
*/}}
{{- define "microservices-app.ns.back" -}}
{{ .Values.namespaces.back }}
{{- end }}

{{/*
Namespace db
*/}}
{{- define "microservices-app.ns.db" -}}
{{ .Values.namespaces.db }}
{{- end }}

{{/*
Nombre del ClusterIssuer activo según certManager.issuerType
*/}}
{{- define "microservices-app.certIssuerName" -}}
{{- if eq .Values.certManager.issuerType "letsencrypt" }}
{{- .Values.certManager.letsencrypt.issuerName }}
{{- else }}
{{- .Values.certManager.selfsigned.issuerName }}
{{- end }}
{{- end }}

{{/*
Anotación cert-manager para Ingress
*/}}
{{- define "microservices-app.certAnnotation" -}}
cert-manager.io/cluster-issuer: {{ include "microservices-app.certIssuerName" . }}
{{- end }}
