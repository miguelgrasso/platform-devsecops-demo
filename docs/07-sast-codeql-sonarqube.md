# 07. SAST: CodeQL y SonarQube

## Qué es

**SAST** (*Static Application Security Testing*) analiza el código fuente sin ejecutarlo para encontrar vulnerabilidades y defectos. El job `sast` usa dos motores:

| | CodeQL | SonarQube Community |
|---|---|---|
| Quién lo hace | GitHub | SonarSource |
| Enfoque | Vulnerabilidades (flujo de datos: de una entrada no confiable a una operación peligrosa) | Calidad + seguridad: bugs, *code smells*, duplicación, *security hotspots* |
| Dónde se ven los resultados | *Security > Code scanning* del repo, y el SARIF en el artifact `reports-sast` | Panel de SonarQube (efímero) y salida del paso de Quality Gate en el log |
| Cómo rompe el pipeline | `scripts/sarif_gate.py`: falla con HIGH o CRITICAL | `scripts/sonar-quality-gate.sh`: falla si el Quality Gate no es `OK` |
| Costo | Gratis en repos públicos | Gratis (Community Build) |

## Por qué está aquí

Los tests comprueban que el código hace lo que debe; el SAST busca lo que **no** debería hacer: una consulta SQL construida con texto del usuario, un deserializador que acepta cualquier clase, una ruta de archivo controlada por el cliente. Encontrarlo en el PR es órdenes de magnitud más barato que en producción.

Dos motores porque tienen fortalezas distintas: CodeQL es más profundo en seguridad; SonarQube cubre mantenibilidad y fiabilidad, y su Quality Gate da un criterio único de "listo para fusionar".

## Cómo funciona

1. **SonarQube arranca como *service container*** al inicio del job. Tarda ~96 s en estar `UP` (medido), tiempo que se solapa con CodeQL.
   - `SONAR_ES_BOOTSTRAP_CHECKS_DISABLE=true`: su Elasticsearch interno exige `vm.max_map_count=262144` en el host, y un service container arranca antes de poder ejecutar `sysctl`. Aceptable para una instancia efímera de un solo análisis.
   - Consumo medido: **2,35 GB de RAM**. El runner de un repo público tiene 16 GB; uno privado, 7 GB. Cabe en ambos porque Nexus va en otro job.
2. **CodeQL** (`init` → compilación → `analyze`):
   - `build-mode: manual` + `./mvnw package`: CodeQL observa la compilación real.
   - `queries: security-extended`: más reglas de seguridad que el conjunto por defecto.
   - `analyze` sube el SARIF a Code scanning y lo deja en `sarif/`.
3. **Gate de CodeQL:** `sarif_gate.py sarif --min-severity HIGH`. CodeQL por sí solo no hace fallar el job; este paso sí.
4. **SonarQube:**
   - `sonar-setup.sh` espera a `UP`, cambia la contraseña `admin/admin` por una aleatoria enmascarada y genera un token de análisis que exporta como `SONAR_TOKEN`.
   - `./mvnw $SONAR_MAVEN_PLUGIN:sonar` envía el análisis (lee el token de la variable de entorno, no de la línea de comandos).
   - `sonar-quality-gate.sh` espera a que el *Compute Engine* procese el análisis y consulta `api/qualitygates/project_status`. Si no es `OK`, imprime las condiciones incumplidas y falla.

**Lo que SonarQube Community NO hace:** análisis de dependencias (SCA). No detecta una librería con CVE conocido; eso lo cubren Trivy (imagen) y Dependabot. Tampoco analiza ramas ni PRs por separado (función de ediciones de pago): cada análisis sustituye al anterior, lo cual da igual en una instancia efímera.

## Cómo probarlo

En local, con Docker:

```bash
docker network create sq
docker run -d --name sonar --network sq -p 9000:9000 -e SONAR_ES_BOOTSTRAP_CHECKS_DISABLE=true \
  sonarqube:26.11.0.134175-community
SONAR_ADMIN_PASSWORD="Ci-$(openssl rand -hex 16)-Aa1" bash scripts/sonar-setup.sh     # imprime export SONAR_TOKEN=...
export SONAR_TOKEN=...                                            # el valor impreso
./mvnw -B -DskipTests package
./mvnw -B org.sonarsource.scanner.maven:sonar-maven-plugin:5.9.0.7382:sonar -Dsonar.host.url=http://localhost:9000
bash scripts/sonar-quality-gate.sh                               # "Quality Gate: OK"
docker rm -f sonar && docker network rm sq
```

Resultado medido en local: `ANALYSIS SUCCESSFUL` y `Quality Gate: OK`.

Para ver el gate de SonarQube romperse, añade código con un problema evidente (por ejemplo una contraseña escrita en el código: `String password = "admin123";`, regla de *security hotspot*) y abre un PR. Para CodeQL, un endpoint que concatene un parámetro en una consulta o en `Runtime.exec`.

## Errores comunes

| Síntoma | Causa | Solución |
|---|---|---|
| `max virtual memory areas vm.max_map_count [65530] is too low` | Falta la variable de bootstrap checks. | `SONAR_ES_BOOTSTRAP_CHECKS_DISABLE=true` (solo instancias efímeras). |
| `sonar-setup.sh` falla con `exit code 22` al cambiar la contraseña | SonarQube exige mayúscula, minúscula, número y carácter especial; una contraseña solo hexadecimal (`openssl rand -hex`) se rechaza. Ocurrió en el primer run real en CI. | Completar la parte aleatoria: `"Ci-$(openssl rand -hex 24)-Aa1"` (ya hecho). |
| `sonar-setup.sh` agota la espera | SonarQube sin memoria o lento. | Ver *Initialize containers* en el log; comprobar RAM del runner. |
| `Not authorized. Please check the user token` | Token no exportado o paso anterior fallido. | Comprobar que `sonar-setup.sh` escribió `SONAR_TOKEN` en `$GITHUB_ENV`. |
| `CodeQL ... default setup is enabled` | *Default setup* activado en la configuración del repo. | Desactivarlo; este repo usa configuración avanzada. |
| CodeQL: `No source code was seen during the build` | La compilación no ocurrió entre `init` y `analyze`. | Mantener `./mvnw package` entre ambos pasos. |
| `sarif_gate.py`: `no se encontró ningún SARIF` | `analyze` no generó salida. | Ver el log de `analyze`. El gate falla a propósito: sin evidencia, no se aprueba. |
| Un hallazgo de CodeQL es un falso positivo | La regla no entiende el contexto. | Descartarlo en *Security > Code scanning* (*Dismiss alert*) con motivo y comentario. El gate lee el SARIF del run, así que además hay que ajustar el código o excluir la regla con justificación. Ver FAQ. |
