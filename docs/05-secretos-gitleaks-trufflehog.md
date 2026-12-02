# 05. Detección de secretos: Gitleaks y TruffleHog

## Qué es

El job `secrets` revisa **todo el historial de git** en busca de credenciales (claves de AWS, tokens de GitHub, claves privadas, contraseñas en URLs...) con dos herramientas:

| Herramienta | Cómo detecta | Falla cuando... | Fortaleza | Limitación |
|---|---|---|---|---|
| [Gitleaks](https://github.com/gitleaks/gitleaks) | Expresiones regulares y entropía para cientos de formatos conocidos. | El texto **tiene el formato** de un secreto. | Detecta también secretos revocados, de prueba o falsos. Muy rápido. | Puede dar falsos positivos. |
| [TruffleHog](https://github.com/trufflesecurity/trufflehog) `--only-verified` | Detecta candidatos y **los prueba** contra el servicio real (por ejemplo, llama a la API de AWS). | La credencial **funciona**. | Prácticamente sin falsos positivos: si avisa, es una emergencia. | No detecta secretos falsos ni ya revocados. |

Ambas corren desde su imagen Docker oficial, fijada por digest.

## Por qué está aquí

Un secreto subido a git es el incidente más común y más barato de provocar. Y no basta con borrarlo en el commit siguiente: **queda en el historial** y cualquiera con acceso al repo (en uno público, todo internet) puede recuperarlo. Hay bots que escanean GitHub en busca de claves de AWS en minutos.

Por eso:
- Se escanea el historial completo (`fetch-depth: 0`), no solo el último commit.
- Es un **gate**: si falla, no se despliega.
- Se usan dos herramientas porque se complementan: Gitleaks por formato (amplio) y TruffleHog por validez (preciso).

## Cómo funciona

```bash
# Gitleaks: --redact oculta el valor en el log (los logs de un repo público son públicos)
docker run --rm -v "$PWD:/repo" "$GITLEAKS_IMAGE" git /repo --redact --verbose --log-opts=HEAD \
  --report-format sarif --report-path /repo/gitleaks.sarif --exit-code 1

# TruffleHog: --fail devuelve 183 si encuentra secretos verificados
docker run --rm -v "$PWD:/repo" "$TRUFFLEHOG_IMAGE" git file:///repo --only-verified --fail --no-update
```

- `--log-opts=HEAD`: recorre el historial completo del commit analizado (en un PR: `main` + los commits del PR). Sin esta opción Gitleaks revisa **todas** las ramas descargadas, y mientras exista la rama del secreto falso fallarían también `main` y cualquier otro PR.
- TruffleHog se ejecuta con `if: always()`, así se ve el resultado de ambas aunque Gitleaks falle primero.
- El SARIF de Gitleaks se guarda como artifact y aparece en la tabla de `report`.
- Gitleaks lee de la raíz `.gitleaks.toml` (reglas por defecto + una excepción acotada para `curl -u "usuario:$VARIABLE"`) y `.gitleaksignore` (huellas exactas de hallazgos históricos ya corregidos, cada una justificada). Ver `preguntas-frecuentes.md`.

**Por qué la demo del secreto falso la bloquea Gitleaks y no TruffleHog:** el secreto de la demo es inventado, así que AWS lo rechazaría. TruffleHog con `--only-verified` lo descarta (correcto: no es un riesgo real). Gitleaks lo bloquea por formato. Este comportamiento es el esperado y es la razón de usar las dos.

**Detalle verificado:** Gitleaks **no** marca la clave de ejemplo de la documentación de AWS (`AKIAIOSFODNN7EXAMPLE`) porque la tiene en su lista de permitidos. La demo usa una clave con prefijo `AKIA` seguido de `ZDEMOFAKE7Q2XJ4R`: formato válido, claramente falsa ("DEMOFAKE"), y Gitleaks la detecta como `aws-access-token`. Aquí y en el script se escribe en dos partes a propósito: si apareciera completa en `main`, Gitleaks bloquearía la rama principal.

## Cómo probarlo

```bash
# Repo actual: debe decir "no leaks found"
docker run --rm -v "$PWD:/repo" ghcr.io/gitleaks/gitleaks:v8.30.1 git /repo --redact

# Escenario de demo (rama con secreto falso + PR que debe fallar)
bash docs/demo/01-secreto-falso.sh
```

Resultado esperado en el PR: job `secrets` en rojo con `leaks found: 1` (regla `aws-access-token`), TruffleHog en verde (0 verificados) y `deploy-smoke` *skipped*. Ver `12-demo-paso-a-paso.md`.

## Errores comunes

| Síntoma | Causa | Solución |
|---|---|---|
| Gitleaks no detecta una clave de "ejemplo" | Algunas claves de documentación están en su allowlist. | Usar un valor con formato válido pero inventado. |
| Falla por un archivo de test con un token de mentira | Falso positivo. | Añadir una excepción **justificada** en `.gitleaks.toml` (ruta concreta o `# gitleaks:allow` en la línea). Ver FAQ. |
| El secreto se borró en el último commit y Gitleaks sigue fallando | Sigue en el historial. | Es correcto. Revocar el secreto y limpiar el historial (ver FAQ). |
| Gitleaks no ve un secreto de un commit antiguo del PR | `fetch-depth` por defecto (1). | Mantener `fetch-depth: 0`. |
| TruffleHog no falla con un secreto obvio | `--only-verified` y el secreto no es válido. | Esperado. Gitleaks cubre ese caso. |
| Se cerró el PR de demo y GitHub sigue mostrando el commit | GitHub conserva `refs/pull/N/head`. | Con un secreto falso no importa. Con uno real: revocar primero (lo único que de verdad protege) y pedir a GitHub Support la purga. |
