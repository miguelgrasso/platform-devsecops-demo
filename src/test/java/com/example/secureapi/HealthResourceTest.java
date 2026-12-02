package com.example.secureapi;

import static io.restassured.RestAssured.given;
import static org.hamcrest.Matchers.equalTo;

import io.quarkus.test.junit.QuarkusTest;
import org.junit.jupiter.api.Test;

/** Verifica el contrato de /health: 200 y {"status":"UP"}. */
@QuarkusTest
class HealthResourceTest {

    @Test
    void healthDevuelveUp() {
        given().when().get("/health")
                .then().statusCode(200)
                .body("status", equalTo("UP"));
    }
}
