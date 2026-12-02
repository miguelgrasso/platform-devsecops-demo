package com.example.secureapi;

import jakarta.ws.rs.GET;
import jakarta.ws.rs.Path;
import jakarta.ws.rs.Produces;
import jakarta.ws.rs.core.MediaType;
import java.util.Map;

/**
 * Endpoint de salud. Lo consultan el HEALTHCHECK de Docker, las probes de Kubernetes
 * y el smoke test del pipeline para saber si la aplicación está viva.
 * Es deliberadamente simple: no depende de ningún sistema externo.
 */
@Path("/health")
public class HealthResource {

    @GET
    @Produces(MediaType.APPLICATION_JSON)
    public Map<String, String> health() {
        return Map.of("status", "UP");
    }
}
