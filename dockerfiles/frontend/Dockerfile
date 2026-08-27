# ---- Build stage ----
FROM node:18-alpine AS builder

# Variables para la URL de los servicios backend
ARG AUTH_API_ADDRESS=http://auth-api:8000
ARG TODOS_API_ADDRESS=http://todos-api:8082

ENV AUTH_API_ADDRESS=${AUTH_API_ADDRESS}
ENV TODOS_API_ADDRESS=${TODOS_API_ADDRESS}

WORKDIR /app

COPY package*.json ./
# Reemplazar node-sass (binarios obsoletos) con sass (Dart Sass, JS puro)
RUN sed -i 's/"node-sass": "[^"]*"/"sass": "^1.69.0"/g' package.json && \
    rm -f package-lock.json
RUN npm install --legacy-peer-deps && \
    mkdir -p node_modules/node-sass && \
    echo '{"name":"node-sass","version":"9.0.0","main":"index.js"}' > node_modules/node-sass/package.json && \
    echo 'module.exports = require("sass");' > node_modules/node-sass/index.js

COPY . .
RUN NODE_OPTIONS=--openssl-legacy-provider npm run build

# ---- Runtime stage (nginx) ----
FROM nginx:1.25-alpine

# Copiar la app compilada
COPY --from=builder /app/dist /usr/share/nginx/html

# Copiar configuración de nginx con proxy inverso
COPY nginx.conf /etc/nginx/conf.d/default.conf

EXPOSE 80

CMD ["nginx", "-g", "daemon off;"]
