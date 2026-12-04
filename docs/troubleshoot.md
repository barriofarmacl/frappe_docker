1. [Fixing MariaDB issues after rebuilding the container](#fixing-mariadb-issues-after-rebuilding-the-container)
1. [docker-compose does not recognize variables from `.env` file](#docker-compose-does-not-recognize-variables-from-env-file)
1. [Windows Based Installation](#windows-based-installation)
1. [Redis Connection Timeout in DevContainer (WSL2)](#redis-connection-timeout-in-devcontainer-wsl2)

### Fixing MariaDB issues after rebuilding the container

For any reason after rebuilding the container if you are not be able to access MariaDB correctly (i.e. `Access denied for user [...]`) with the previous configuration. Follow these instructions.

First test for network issues. Manually connect to the database through the `backend` container:

```
docker exec -it frappe_docker-backend-1 bash
mysql -uroot -padmin -hdb
```

Replace `root` with the database root user name, `admin` with the root password, and `db` with the service name specified in the docker-compose `.yml` configuration file. If the connection to the database is successful, then the network configuration is correct and you can proceed to the next step. Otherwise, modify the docker-compose `.yml` configuration file, in the `configurator` service's `environment` section, to use the container names (`frappe_docker-db-1`, `frappe_docker-redis-cache-1`, `frappe_docker-redis-queue-1` or as otherwise shown with `docker ps`) instead of the service names and rebuild the containers.

Then, the parameter `'db_name'@'%'` needs to be set in MariaDB and permission to the site database suitably assigned to the user.

This step has to be repeated for all sites available under the current bench.
Example shows the queries to be executed for site `localhost`

Open sites/localhost/site_config.json:

```shell
code sites/localhost/site_config.json
```

and take note of the parameters `db_name` and `db_password`.

Enter MariaDB Interactive shell:

```shell
mysql -uroot -padmin -hdb
```

The parameter `'db_name'@'%'` must not be duplicated. Verify that it is unique with the command:

```
SELECT User, Host FROM mysql.user;
```

Delete duplicated entries, if found, with the following:

```
DROP USER 'db_name'@'host';
```

Modify permissions by executing following queries replacing `db_name` and `db_password` with the values found in site_config.json.

```sql
-- if there is no user created already first try to created it using the next command
-- CREATE USER 'db_name'@'%' IDENTIFIED BY 'your_password';
-- skip the upgrade command below if you use the create command above
UPDATE mysql.global_priv SET Host = '%' where User = 'db_name'; FLUSH PRIVILEGES;
SET PASSWORD FOR 'db_name'@'%' = PASSWORD('db_password'); FLUSH PRIVILEGES;
GRANT ALL PRIVILEGES ON `db_name`.* TO 'db_name'@'%' IDENTIFIED BY 'db_password' WITH GRANT OPTION; FLUSH PRIVILEGES;
EXIT;
```

Note: For MariaDB 10.3 and older use `mysql.user` instead of `mysql.global_priv`.

### docker-compose does not recognize variables from `.env` file

If you are using old version of `docker-compose` the .env file needs to be located in directory from where the docker-compose command is executed. There may also be difference in official `docker-compose` and the one packaged by distro. Use `--env-file=.env` if available to explicitly specify the path to file.

### Windows Based Installation

- Set environment variable `COMPOSE_CONVERT_WINDOWS_PATHS` e.g. `set COMPOSE_CONVERT_WINDOWS_PATHS=1`
- While using docker machine, port-forward the ports of VM to ports of host machine. (ports 8080/8000/9000)
- Name all the sites ending with `.localhost`. and access it via browser locally. e.g. `http://site1.localhost`

### Redis Connection Timeout in DevContainer (WSL2)

**Síntoma:** Al ejecutar `bench start` dentro del devcontainer, aparece el error:

```
ConnectionTimeoutError: Connection timeout
at Socket.<anonymous> (/workspace/development/frappe-bench/apps/frappe/node_modules/@redis/client/dist/lib/client/socket.js:177:124)
```

El servicio `socketio.1` falla y detiene todos los demás servicios (web, worker, schedule, watch).

**Causa:** Problema de conectividad de red entre contenedores Docker en WSL2. Aunque los contenedores están en la misma red Docker, no hay conectividad real entre ellos (ping muestra 100% packet loss, conexiones TCP timeout).

**Solución:**

1. **Verificar que Docker está corriendo:**
   ```bash
   docker ps
   # Si no está corriendo:
   sudo dockerd > /tmp/dockerd.log 2>&1 &
   ```

2. **Configurar red explícita en docker-compose.yml:**
   
   Asegúrate de que todos los servicios estén en la misma red explícita:
   
   ```yaml
   services:
     redis-cache:
       image: docker.io/redis:7.2-alpine
       networks:
         - devcontainer_default
     
     redis-queue:
       image: docker.io/redis:7.2-alpine
       networks:
         - devcontainer_default
     
     frappe:
       # ... otras configuraciones ...
       networks:
         - devcontainer_default
       depends_on:
         - redis-cache
         - redis-queue
         - mariadb
   
   networks:
     devcontainer_default:
       driver: bridge
       name: devcontainer_default
   ```

3. **Eliminar red problemática si existe:**
   ```bash
   docker network rm devcontainer_default 2>/dev/null || echo "Red no existe"
   ```

4. **Reiniciar Windows (solución más efectiva):**
   
   En WSL2, los problemas de red Docker a veces se resuelven solo con un reinicio completo de Windows. Esto reinicializa:
   - Las redes Docker
   - El estado de red de WSL2
   - Las conexiones entre contenedores

5. **Verificar conectividad después del reinicio:**
   ```bash
   # Verificar que los contenedores están en la misma red
   docker network inspect devcontainer_default --format '{{range .Containers}}{{.Name}} {{end}}'
   
   # Probar ping desde el contenedor frappe
   docker exec frappe_docker_devcontainer-frappe-1 ping -c 2 redis-cache
   
   # Probar conexión TCP
   docker exec frappe_docker_devcontainer-frappe-1 bash -c 'python3 << EOF
   import socket
   sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
   sock.settimeout(3)
   result = sock.connect_ex(("redis-cache", 6379))
   if result == 0:
       print("✅ Conexión TCP exitosa")
       sock.close()
   else:
       print(f"❌ Error: {result}")
   EOF'
   ```

6. **Verificar configuración de Redis en Frappe:**
   ```bash
   docker exec frappe_docker_devcontainer-frappe-1 cat /workspace/development/frappe-bench/sites/common_site_config.json | grep redis
   ```
   
   Debe mostrar:
   ```json
   "redis_cache": "redis://redis-cache:6379?socket_timeout=500&socket_connect_timeout=10&socket_keepalive=1",
   "redis_queue": "redis://redis-queue:6379?socket_timeout=500&socket_connect_timeout=10&socket_keepalive=1",
   "redis_socketio": "redis://redis-queue:6379?socket_timeout=500&socket_connect_timeout=10&socket_keepalive=1"
   ```

**Notas adicionales:**

- Si Docker no inicia automáticamente en WSL2, agrega al `~/.bashrc`:
  ```bash
  # Iniciar Docker automáticamente si no está corriendo
  if ! pgrep -x "dockerd" > /dev/null; then
      sudo dockerd > /tmp/dockerd.log 2>&1 &
  fi
  ```

- El atributo `version` en docker-compose.yml está obsoleto en docker-compose v2+. Puedes eliminarlo para evitar warnings.

- Si el problema persiste después del reinicio, verifica que no haya múltiples instancias de `dockerd` corriendo:
  ```bash
  ps aux | grep dockerd | grep -v grep
  ```

### Redo installation

- If you have made changes and just want to start over again (abandoning all changes), remove all docker
  - containers
  - images
  - volumes
- Install a fresh
