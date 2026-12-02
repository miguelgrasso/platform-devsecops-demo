package com.example.secureapi;

/** Elemento del catálogo de ejemplo. Un record es inmutable: no hay estado que proteger. */
public record Item(int id, String name) {
}
