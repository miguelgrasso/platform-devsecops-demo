#!/usr/bin/env bash
# =============================================================================
# Escenario 2: introducir una dependencia con una vulnerabilidad CRITICAL
# conocida y ver qué controles reaccionan.
#
# Dependencia: org.apache.logging.log4j:log4j-core 2.14.1
#   CVE-2021-44228 ("Log4Shell"), CVSS 10.0, CRITICAL. Ejecución remota de
#   código. Corregida en 2.15.0+ (recomendado 2.17.1+).
#
# Qué pasa en el PR:
#   - build-scan (Trivy sobre la imagen): FALLA. El jar vulnerable queda en
#     /app/lib/main de la imagen y Trivy lo detecta. Es el gate que bloquea.
#   - deploy-smoke: SKIPPED (no se despliega nada vulnerable).
#   - sast (CodeQL/SonarQube): PASA. Analizan NUESTRO código, no el de las
#     librerías. SonarQube Community no hace análisis de dependencias (SCA).
#   - Dependabot: no comenta el PR. Sus alertas se calculan sobre la rama por
#     defecto; si esto llegara a main, crearía una alerta y un PR de
#     actualización. Ver docs/06-dependencias-dependabot.md.
#
# El cambio va en una rama aparte; main nunca se toca. Para revertir:
#   bash docs/demo/99-limpieza.sh
# =============================================================================
set -euo pipefail

RAMA="demo/dependencia-vulnerable"
# shellcheck source=docs/demo/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

comprobar_punto_de_partida
crear_rama "$RAMA"

echo "==> Añadiendo log4j-core 2.14.1 (CVE-2021-44228) al pom.xml"
# Se inserta dentro de <dependencies> del proyecto, que es el que va DESPUÉS
# de </dependencyManagement> (el primero es el de gestión de versiones y
# añadirlo allí no lo incluiría en la imagen).
awk '
  /<\/dependencyManagement>/ { tras_gestion = 1 }
  { print }
  tras_gestion && /<dependencies>/ && !hecho {
    print "        <!-- DEMO: dependencia VULNERABLE a propósito (Log4Shell, CVE-2021-44228). NO fusionar. -->"
    print "        <dependency>"
    print "            <groupId>org.apache.logging.log4j</groupId>"
    print "            <artifactId>log4j-core</artifactId>"
    print "            <version>2.14.1</version>"
    print "        </dependency>"
    hecho = 1
  }
' pom.xml > pom.xml.tmp && mv pom.xml.tmp pom.xml

git diff --stat
git add pom.xml
git commit -q -m "demo: añade log4j-core 2.14.1 vulnerable (NO fusionar)"

publicar_rama_y_pr "$RAMA" \
  "DEMO: dependencia vulnerable (Log4Shell)" \
  "Escenario 2 de docs/12-demo-paso-a-paso.md. Debe fallar **build-scan** (Trivy: CVE-2021-44228 CRITICAL en log4j-core 2.14.1) y **deploy-smoke** debe quedar *skipped*. No fusionar."

echo
echo "Qué mirar en el run del PR:"
echo "  - build-scan: rojo, tabla de Trivy con CVE-2021-44228 (CRITICAL) en log4j-core."
echo "  - deploy-smoke: skipped."
echo "  - sast: verde (no analiza librerías)."
echo "  - report: la fila 'Trivy (image)' con CRITICAL > 0."
