package com.elgris.usersapi;

import com.elgris.usersapi.security.JwtAuthenticationFilter;
import io.prometheus.client.hotspot.DefaultExports;
import io.prometheus.client.spring.boot.EnablePrometheusEndpoint;
import io.prometheus.client.spring.boot.EnableSpringBootMetricsCollector;
import org.springframework.boot.SpringApplication;
import org.springframework.boot.autoconfigure.SpringBootApplication;
import org.springframework.boot.web.servlet.FilterRegistrationBean;
import org.springframework.context.annotation.Bean;

// @EnablePrometheusEndpoint registra el endpoint GET /prometheus en formato Prometheus.
// @EnableSpringBootMetricsCollector expone las métricas del actuator de Spring Boot 1.5.x.
@SpringBootApplication
@EnablePrometheusEndpoint
@EnableSpringBootMetricsCollector
public class UsersApiApplication {

	public static void main(String[] args) {
		// Registra métricas JVM estándar (GC, memoria, threads, etc.)
		DefaultExports.initialize();
		SpringApplication.run(UsersApiApplication.class, args);
	}
}
