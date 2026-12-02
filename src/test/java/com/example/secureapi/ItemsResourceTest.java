package com.example.secureapi;

import static io.restassured.RestAssured.given;
import static org.hamcrest.Matchers.equalTo;
import static org.hamcrest.Matchers.hasSize;

import io.quarkus.test.junit.QuarkusTest;
import org.junit.jupiter.api.Test;

/** Verifica el contrato de /items: cantidad de elementos y forma de cada uno. */
@QuarkusTest
class ItemsResourceTest {

    @Test
    void itemsDevuelveTresElementos() {
        given().when().get("/items")
                .then().statusCode(200)
                .body("$", hasSize(3));
    }

    @Test
    void primerItemTieneIdYNombre() {
        given().when().get("/items")
                .then().statusCode(200)
                .body("[0].id", equalTo(1))
                .body("[0].name", equalTo("teclado"));
    }
}
