# 11. Kubernetes y kind

## Qué es

- **`k8s/`**: los manifiestos que despliegan la API.

  | Archivo | Contenido |
  |---|---|
  | `namespace.yaml` | Namespace `secure-api` con Pod Security Admission en modo `restricted`. |
  | `deployment.yaml` | 1 réplica, `securityContext` endurecido, recursos, probes y `/tmp` en `emptyDir`. |
  | `service.yaml` | Service `ClusterIP` puerto 80 → 8080. |
  | `kustomization.yaml` | Lista los tres y garantiza que el namespace se cree primero. |

- **[kind](https://kind.sigs.k8s.io/)** (*Kubernetes in Docker*): un clúster Kubernetes real cuyos nodos son contenedores Docker. En CI se crea dentro del runner de GitHub Actions, se usa para el smoke test y desaparece con el runner. Cero costo.

## Por qué está aquí

1. **Probar el despliegue, no solo la imagen.** Una imagen puede pasar Trivy y aun así no arrancar con `readOnlyRootFilesystem` o `runAsNonRoot`. El smoke test lo detecta antes de producción.
2. **Configuración segura como código.** Los manifiestos se escanean con Trivy config en `iac-validate` y Kubernetes los hace cumplir al aplicarlos.

## Cómo funciona

### Controles del `securityContext`

| Campo | Qué impide |
|---|---|
| `runAsNonRoot: true`, `runAsUser: 10001` | Ejecutar como root. Kubernetes no arranca el contenedor si el UID es 0. |
| `allowPrivilegeEscalation: false` | Ganar privilegios con binarios setuid. |
| `readOnlyRootFilesystem: true` | Escribir en el sistema de archivos de la imagen (dejar malware, cambiar código). |
| `capabilities.drop: [ALL]` | Usar capacidades del kernel (red cruda, montar discos, etc.). |
| `seccompProfile: RuntimeDefault` | Llamadas al sistema peligrosas. |
| `automountServiceAccountToken: false` | Usar la identidad del pod contra la API de Kubernetes. |
| `resources.requests/limits` | Que un pod consuma todo el nodo (denegación de servicio). |

### Defensa en profundidad con Pod Security Admission

El namespace tiene `pod-security.kubernetes.io/enforce: restricted`. Si alguien borra el `securityContext` del Deployment, el clúster **rechaza** el pod. Verificado en kind:

```text
$ kubectl -n secure-api run inseguro --image=busybox:1.37 --restart=Never -- sleep 5
Error from server (Forbidden): pods "inseguro" is forbidden: violates PodSecurity "restricted:latest":
allowPrivilegeEscalation != false ..., unrestricted capabilities ..., runAsNonRoot != true ..., seccompProfile ...
```

### Flujo en el pipeline (job `deploy-smoke`)

1. Descarga la imagen que `build-scan` construyó y escaneó (artifact `docker save`).
2. Crea el clúster kind con un nodo de versión fijada.
3. `kind load image-archive`: copia la imagen al nodo. No hay registro de por medio; por eso `imagePullPolicy: IfNotPresent`.
4. `scripts/smoke-test.sh`: `kubectl apply -k k8s/`, `kubectl rollout status` (espera a que el pod esté listo) y una petición a `/health`.
5. La petición usa el **proxy de la API de Kubernetes** (`kubectl get --raw .../services/secure-api:http/proxy/health`): no requiere `port-forward` en segundo plano ni exponer puertos.
6. Si algo falla, el script imprime `kubectl describe` y los logs del pod para depurar desde el log del job.

## Cómo probarlo

Requiere Docker, [kind](https://kind.sigs.k8s.io/docs/user/quick-start/#installation) y kubectl.

```bash
docker build -t secure-api:ci .
kind create cluster --name devsecops-local
kind load docker-image secure-api:ci --name devsecops-local
kubectl apply -k k8s/
kubectl -n secure-api rollout status deploy/secure-api --timeout=120s
kubectl get --raw "/api/v1/namespaces/secure-api/services/secure-api:http/proxy/health"
# {"status":"UP"}
kind delete cluster --name devsecops-local
```

O con el script del pipeline: `CLUSTER=devsecops-local ./scripts/smoke-test.sh`.

Escaneo de los manifiestos:

```bash
docker run --rm -v "$PWD:/w" aquasec/trivy:0.77.0 config --severity HIGH,CRITICAL --exit-code 1 /w/k8s
```

## Errores comunes

| Síntoma | Causa | Solución |
|---|---|---|
| `ErrImagePull` / `ImagePullBackOff` | La imagen no se cargó en kind o `imagePullPolicy: Always`. | `kind load docker-image secure-api:ci` y mantener `IfNotPresent`. |
| `namespaces "secure-api" not found` | Se usó `kubectl apply -f k8s/` (orden alfabético). | Usar `kubectl apply -k k8s/`. |
| `CreateContainerConfigError: image has non-numeric user` | Dockerfile con `USER app`. | `USER 10001`. |
| `CrashLoopBackOff` con `Read-only file system` | Falta el `emptyDir` en `/tmp`. | Mantener el volumen `tmp`. |
| `OOMKilled` | `limits.memory` demasiado bajo para la JVM. | Subir el límite o reducir `MaxRAMPercentage`. |
| `rollout status` agota el tiempo | La readiness probe nunca pasa. | Ver `kubectl -n secure-api describe pod` y `kubectl logs`. |
| Trivy marca `KSV-0110 Workloads in the default namespace` | Recursos sin namespace. | Ya resuelto con `namespace.yaml`. |
