# ---- Build & Runtime ----
FROM node:18-alpine

WORKDIR /app

# Instalar dependencias primero (cache de capas)
COPY package*.json ./
RUN npm install --production

# Copiar código fuente
COPY . .

EXPOSE 8082

CMD ["node", "server.js"]
