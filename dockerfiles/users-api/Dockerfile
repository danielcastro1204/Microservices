# ---- Build stage ----
FROM maven:3.9-eclipse-temurin-8 AS builder

WORKDIR /app

# Copiar pom.xml primero para aprovechar cache de capas
COPY pom.xml .
RUN mvn dependency:go-offline -B -q

# Copiar código fuente y compilar
COPY src ./src
RUN mvn clean package -DskipTests -B -q

# ---- Runtime stage ----
FROM eclipse-temurin:8-jre-jammy

WORKDIR /app
COPY --from=builder /app/target/users-api-0.0.1-SNAPSHOT.jar app.jar

EXPOSE 8083

ENTRYPOINT ["java", \
  "-Djava.security.egd=file:/dev/./urandom", \
  "-jar", "app.jar"]
