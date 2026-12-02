package com.example.secureapi;

import jakarta.ws.rs.GET;
import jakarta.ws.rs.Path;
import jakarta.ws.rs.Produces;
import jakarta.ws.rs.core.MediaType;
import java.util.List;

/**
 * Devuelve una lista fija de items. No hay base de datos ni entrada del usuario:
 * la superficie de ataque es mínima a propósito, porque el objetivo del repositorio
 * es demostrar los controles del pipeline y no la lógica de negocio.
 */
@Path("/items")
public class ItemsResource {

    private static final List<Item> ITEMS = List.of(
            new Item(1, "teclado"),
            new Item(2, "monitor"),
            new Item(3, "raton"));

    @GET
    @Produces(MediaType.APPLICATION_JSON)
    public List<Item> list() {
        return ITEMS;
    }
}
