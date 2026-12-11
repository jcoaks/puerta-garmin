# Puerta

Abre la reja de tu casa con un toque en el reloj. Una app para relojes **Garmin** (probada en el **Instinct 3 AMOLED**; también compilada para el **vívoactive 6**) manda la orden a un servicio propio que corre en un servidor de casa, y éste da un pulso corto a la hembrilla eléctrica a través de un apagador inteligente **Tapo**.

Sin nube de terceros para el control y sin Home Assistant.

![Las cuatro pantallas de la app: Listo, Abriendo, Abierta y Error](docs/pantallas.svg)

## Contenido

1. [Cómo funciona](#cómo-funciona)
2. [Arquitectura](#arquitectura)
3. [Comunicaciones](#comunicaciones)
4. [Seguridad](#seguridad)
5. [Requisitos](#requisitos)
6. [Estructura del repositorio](#estructura-del-repositorio)
7. [Instalación del backend](#instalación-del-backend)
8. [Instalación de la app del reloj](#instalación-de-la-app-del-reloj)
9. [Referencia](#referencia)
10. [Solución de problemas](#solución-de-problemas)
11. [Límites conocidos](#límites-conocidos)

---

## Cómo funciona

1. Abres la app **Puerta** en el reloj y pulsas **START**.
2. El reloj le pide al teléfono que haga una petición HTTPS `POST /door/open` con un token secreto.
3. La petición llega, por internet, al servidor de casa a través de **Tailscale Funnel**.
4. El servicio (FastAPI, en Docker) valida el token y los límites de uso.
5. El servicio enciende el apagador **Tapo** por la red local, espera una fracción de segundo y lo apaga. Ese pulso hace que la hembrilla suelte la puerta.
6. La respuesta vuelve por el mismo camino y el reloj vibra y muestra **Abierta**.

Todo el recorrido tarda alrededor de un segundo.

## Arquitectura

La solución se reparte en cuatro lugares: la muñeca, el bolsillo, internet y la casa.

```mermaid
flowchart LR
    subgraph muneca["En la muñeca"]
        W["Reloj Garmin<br/>Instinct 3 AMOLED<br/><i>App Connect IQ (Monkey C)</i>"]
    end
    subgraph bolsillo["En el bolsillo"]
        P["Teléfono<br/><i>app Garmin Connect</i>"]
    end
    subgraph internet["Internet"]
        F["Tailscale Funnel<br/><i>HTTPS con certificado válido</i>"]
    end
    subgraph casa["En casa"]
        S["Servidor Ubuntu<br/><i>Docker: FastAPI en 127.0.0.1:8788</i>"]
        T["Apagador Tapo S505<br/><i>Wi-Fi, IP fija</i>"]
        L["Hembrilla eléctrica"]
    end

    W -->|"Bluetooth LE"| P
    P -->|"HTTPS POST /door/open<br/>Authorization: Bearer"| F
    F -->|"túnel Tailscale"| S
    S -->|"red local (KLAP)<br/>ON, espera, OFF"| T
    T -->|"relé"| L
```

### Qué hace cada pieza

| Pieza | Dónde corre | Qué hace |
|---|---|---|
| **App del reloj** | Garmin Instinct 3 AMOLED o vívoactive 6 (Connect IQ, Monkey C) | Muestra el estado, lee el botón START y hace la petición web. Lleva compilados la URL y el token. |
| **Garmin Connect** | Teléfono | Hace de puente: el reloj no tiene Wi-Fi ni datos, así que sus peticiones web salen por el teléfono. |
| **Tailscale Funnel** | Servidor + red de Tailscale | Publica el servicio en internet con un nombre `https://<equipo>.<tailnet>.ts.net` y un certificado válido, que Garmin exige. |
| **Servicio `puerta`** | Contenedor Docker en el servidor | Autentica, limita el uso y controla el apagador. Escucha solo en `127.0.0.1`. |
| **Apagador Tapo S505** | Pared, Wi-Fi de casa | Da corriente a la hembrilla. Se controla de forma local con `python-kasa`, sin pasar por la nube de TP-Link. |
| **Hembrilla eléctrica** | Puerta | Al recibir corriente, libera el pestillo. |

### Secuencia de una apertura

```mermaid
sequenceDiagram
    autonumber
    actor J as Tú
    participant R as Reloj
    participant P as Teléfono
    participant F as Funnel
    participant B as Servicio (FastAPI)
    participant T as Tapo S505

    J->>R: Pulsa START
    R->>R: Pantalla "Abriendo"
    R->>P: makeWebRequest (Bluetooth)
    P->>F: POST /door/open + Bearer token
    F->>B: Proxy a 127.0.0.1:8788
    B->>B: Valida token y límites
    B->>T: Inicia sesión y turn_on()
    Note over B,T: espera PULSE_SECONDS
    B->>T: turn_off()
    B-->>F: 200 {"ok": true}
    F-->>P: 200
    P-->>R: 200
    R->>J: Vibra · "Abierta"
    B--)B: Aviso opcional a Telegram
```

## Comunicaciones

| Tramo | Protocolo | Cifrado y autenticación |
|---|---|---|
| Reloj → teléfono | Bluetooth LE (lo gestiona Garmin Connect) | Emparejamiento Garmin |
| Teléfono → Funnel | HTTPS (TLS) sobre internet | Certificado válido del dominio `*.ts.net` + token Bearer en la cabecera `Authorization` |
| Funnel → servidor | Túnel de Tailscale | Cifrado de Tailscale |
| Funnel → servicio | HTTP a `127.0.0.1:8788` | Local a la máquina, sin exposición a la red |
| Servicio → Tapo | HTTP local con protocolo KLAP | Cifrado del protocolo, con las credenciales de la cuenta Tapo |
| Servicio → Telegram (opcional) | HTTPS a `api.telegram.org` | Token del bot |

## Seguridad

Como el servicio está en internet, la protección vive en el backend:

- **Token Bearer** comparado en tiempo constante (`hmac.compare_digest`).
- **Bloqueo de intentos inválidos:** tras 10 tokens inválidos seguidos, los intentos siguientes se rechazan con 429 durante 5 minutos y se avisa por Telegram.
  Un token válido **nunca se bloquea**: el token tiene 256 bits (`openssl rand -hex 32`), así que adivinarlo es inviable a cualquier ritmo, y de ese modo nadie puede dejarte fuera mandando intentos falsos.
- **Mínimo entre aperturas:** 5 segundos, para evitar pulsos repetidos.
- **Apagado garantizado:** el `OFF` va en un bloque `finally`, así que se ejecuta aunque falle algo a mitad del pulso.
- **Respaldo en el apagador:** el auto-apagado de 1 segundo configurado en la app Tapo corta la corriente aunque el servidor muera con el relé encendido.
- **Sin documentación pública:** `/docs`, `/redoc` y `/openapi.json` están desactivados.
- **Solo localhost:** el contenedor escucha en `127.0.0.1`; lo único que lo alcanza desde fuera es Funnel.
- **Secretos fuera de git:** `.env`, `secrets.xml`, los `.prg` y la clave de desarrollador están en `.gitignore`.
- **Aviso opcional por Telegram** en cada apertura, error y bloqueo.

## Requisitos

### Hardware

- **Reloj:** Garmin Instinct 3 AMOLED 45 mm o 50 mm (solo botones), o vívoactive 6 (táctil y botones).
- **Teléfono** con la app **Garmin Connect**, emparejado con el reloj.
- **Apagador inteligente Tapo** conectado a la hembrilla. Probado con el **S505** de una tecla.
- **Hembrilla eléctrica** (la actual funciona con corriente alterna y zumba al activarse).
- **Servidor** siempre encendido en la red de casa (probado con Ubuntu Server).

### Software y cuentas

| Dónde | Qué |
|---|---|
| Servidor | Docker con Compose, Tailscale instalado y con sesión iniciada |
| Cuenta Tailscale | **HTTPS Certificates** activado y **Funnel** permitido para tu equipo (política de acceso, `nodeAttrs`) |
| App Tapo | **Compatibilidad con terceros** activada (Yo → Tapo Lab), IP fija reservada en el router y **auto-apagado a 1 s** |
| Computadora de desarrollo | Connect IQ SDK (probado con 9.3.1) y los dispositivos de tu reloj (Instinct 3 AMOLED o vívoactive 6), JDK, una clave de desarrollador de Garmin |
| Para instalar en el reloj | Un cable USB de datos y, en Mac, una app MTP como OpenMTP |
| Opcional | Un bot de Telegram para los avisos |

Versiones del backend (fijadas en `requirements.txt`): Python 3.12, FastAPI 0.167.0, Uvicorn 0.56.0, python-kasa 0.13.0, httpx 0.29.0.

## Estructura del repositorio

```
.
├── backend/
│   ├── app.py               Servicio FastAPI: POST /door/open y GET /health
│   ├── Dockerfile           Imagen de Python 3.12 que sirve en 127.0.0.1:8788
│   ├── docker-compose.yml   Red de host para alcanzar el Tapo en la LAN
│   ├── requirements.txt     Dependencias con versión fija
│   └── .env.example         Plantilla de configuración (copia a .env)
├── watch/
│   ├── manifest.xml         Productos: instinct3amoled45mm, 50mm y vivoactive6
│   ├── monkey.jungle        Proyecto Connect IQ
│   ├── secrets.example.xml  Plantilla de URL y token (copia a resources/secrets/secrets.xml)
│   ├── source/
│   │   ├── DoorApp.mc       Entrada de la app
│   │   ├── DoorView.mc      Pantalla: aro de 60 marcas, puerta y textos
│   │   └── DoorDelegate.mc  Botón START, petición web y manejo de errores
│   ├── resources/           Ícono (60×60) y cadenas
│   └── resources-vivoactive6/  Ícono (54×54) y texto para pantalla táctil
└── docs/
    └── pantallas.svg        Imagen de las cuatro pantallas
```

## Instalación del backend

Se hace en el servidor.

### 1. Preparar el Tapo

1. En la app Tapo, activa **Yo → Tapo Lab → Compatibilidad con terceros**.
2. Reserva una IP fija para el apagador en tu router.
3. Deja el **auto-apagado a 1 segundo**: el servicio hace el pulso, y esto queda como respaldo.

### 2. Configurar y levantar el servicio

```bash
cd backend
cp .env.example .env
# edita .env: IP del Tapo, correo y clave de la cuenta Tapo, y un token largo
# token: openssl rand -hex 32
docker compose up -d --build
```

Comprobar que está vivo, sin abrir nada:

```bash
curl http://127.0.0.1:8788/health        # {"ok":true}
```

Prueba local (**esto abre la reja**):

```bash
curl -X POST -H "Authorization: Bearer TU_TOKEN" http://127.0.0.1:8788/door/open
```

### 3. Publicar con Tailscale Funnel

Antes, en la consola de Tailscale: activa **HTTPS Certificates** (página DNS) y permite el atributo `funnel` en la política de acceso. Después:

```bash
sudo tailscale funnel --bg 8788
tailscale funnel status          # muestra la URL https://<equipo>.<tailnet>.ts.net
```

Prueba desde fuera de tu red (por ejemplo con los datos del teléfono):

```bash
curl -X POST -H "Authorization: Bearer TU_TOKEN" https://<equipo>.<tailnet>.ts.net/door/open
```

> Si el puerto 8788 ya lo usa otro servicio, cámbialo en el `Dockerfile` y en el comando de Funnel.

## Instalación de la app del reloj

Se hace en tu computadora.

### 1. Herramientas

1. Instala el **Connect IQ SDK Manager**, descarga un SDK y los dispositivos **Instinct 3 AMOLED 45mm / 50mm**.
2. Instala un **JDK** (en Mac: `brew install openjdk`).
3. Crea tu **clave de desarrollador** y guárdala fuera del proyecto, con respaldo. Sin ella no puedes actualizar la app en el reloj:

   ```bash
   mkdir -p ~/.garmin && chmod 700 ~/.garmin
   openssl genrsa -out ~/.garmin/developer_key.pem 4096
   openssl pkcs8 -topk8 -inform PEM -outform DER -in ~/.garmin/developer_key.pem \
     -out ~/.garmin/developer_key.der -nocrypt
   chmod 600 ~/.garmin/developer_key.* && rm ~/.garmin/developer_key.pem
   ```

### 2. URL y token

La app lleva la URL y el token compilados, porque las apps cargadas por USB no muestran ajustes en Garmin Connect:

```bash
cp watch/secrets.example.xml watch/resources/secrets/secrets.xml
# edita secrets.xml: tu URL de Funnel (termina en /door/open) y el mismo API_TOKEN del backend
```

### 3. Compilar

```bash
cd watch
monkeyc -f monkey.jungle -d instinct3amoled45mm -o bin/Puerta.prg \
        -y ~/.garmin/developer_key.der -w
```

Usa `instinct3amoled50mm` si tu reloj es el de 50 mm, o `vivoactive6` para el vívoactive 6. Para probarlo antes en el simulador, ejecuta `connectiq` y luego `monkeydo bin/Puerta.prg instinct3amoled45mm`. **El simulador sí abre la reja**, porque llama al servicio real.

### 4. Instalar en el reloj

1. Conecta el reloj por USB.
2. Copia `Puerta.prg` a la carpeta **`GARMIN/Apps/`** del reloj (en Mac, con OpenMTP).
3. Desconecta el cable. La app **Puerta** aparece en la lista de aplicaciones.

Tip: asígnala a una tecla rápida del reloj para abrirla en un toque. El teléfono debe estar cerca, con Bluetooth y con Garmin Connect abierto o en segundo plano.

## Referencia

### Configuración del backend (`backend/.env`)

| Variable | Obligatoria | Por defecto | Para qué sirve |
|---|---|---|---|
| `TAPO_HOST` | sí | | IP fija del apagador |
| `TAPO_USER` | sí | | Correo de la cuenta Tapo (distingue mayúsculas) |
| `TAPO_PASS` | sí | | Clave de la cuenta Tapo |
| `API_TOKEN` | sí | | Token que debe enviar el reloj |
| `PULSE_SECONDS` | no | `1` en el código, `0.1` en `.env.example` | Duración del pulso |
| `MIN_INTERVAL` | no | `5` | Segundos mínimos entre aperturas |
| `MAX_FAILS` | no | `10` | Tokens inválidos seguidos antes de bloquear |
| `LOCKOUT_SECONDS` | no | `300` | Duración del bloqueo |
| `TELEGRAM_BOT_TOKEN`, `TELEGRAM_CHAT_ID` | no | | Activan los avisos por Telegram |

### API

| Método y ruta | Descripción |
|---|---|
| `POST /door/open` | Da el pulso. Requiere `Authorization: Bearer <token>`. |
| `GET /health` | Devuelve `{"ok": true}`. No toca el apagador. |

| Código | Significado | Lo que muestra el reloj |
|---|---|---|
| `200` | Apertura hecha | Abierta, y vibra 200 ms |
| `401` | Token ausente o inválido | Token invalido |
| `429` | Menos de `MIN_INTERVAL` desde la última apertura, o intento inválido durante el bloqueo | Espera unos segundos |
| `502` | No se pudo contactar con el apagador | Apagador sin respuesta |
| `-104` (en el reloj) | Sin conexión con el teléfono | Sin conexion al telefono |
| `-2` / `-3` (en el reloj) | El teléfono no responde | Telefono no responde |

Los errores hacen vibrar el reloj 800 ms. Cualquier otro código se muestra como `Codigo N`.

### Pantallas de la app

Se dibujan por código, sin imágenes, a partir del tamaño de la pantalla (diseñadas sobre 390 px):

| Estado | Aro de 60 marcas | Puerta | Texto |
|---|---|---|---|
| **Listo** | apagadas | blanca | Abrir · Pulsa START (vívoactive 6: Toca la pantalla) |
| **Abriendo** | se encienden en amarillo, una a una | amarilla | Abriendo · Un momento |
| **Abierta** | todas en verde | con la hoja abierta | Abierta · Puerta abierta |
| **Error** | todas en rojo | con un signo de exclamación | Error · el mensaje |

## Solución de problemas

| Síntoma | Causa probable | Qué hacer |
|---|---|---|
| El servicio arranca pero `AuthenticationError` al abrir | Correo o clave de Tapo incorrectos, o la compatibilidad con terceros no se aplicó | Revisa mayúsculas del correo, desactiva y activa "Compatibilidad con terceros" y reinicia el apagador |
| `Error 401` en el reloj | El token compilado no coincide con `API_TOKEN` | Corrige `secrets.xml`, recompila y reinstala |
| "Sin conexion al telefono" | Bluetooth apagado o Garmin Connect cerrado | Revisa el teléfono y la conexión del reloj |
| `curl` a la URL pública se queda colgado desde tu computadora | El DNS interno de Tailscale resuelve a la IP privada | Prueba desde datos móviles, o reconecta Tailscale |
| "Espera unos segundos" | Pasaron menos de 5 s desde la última apertura | Espera unos segundos y vuelve a pulsar START |
| La reja zumba pero no abre | El pulso es demasiado corto para tu hembrilla | Sube `PULSE_SECONDS` (0.3 sirve de punto seguro) y recrea el contenedor |
| `libmtp` no puede copiar al reloj | El Instinct 3 no acepta ese método de escritura | Usa OpenMTP |

## Límites conocidos

- **La seguridad depende del token:** si se filtra, quien lo tenga puede abrir (con al menos 5 s entre aperturas). Cámbialo en cuanto lo sospeches.
- **El reloj depende del teléfono**, con Bluetooth e internet.
- **Sin luz o sin internet en casa no abre.** Conserva la llave física.
- **Si pierdes el reloj:** cambia `API_TOKEN` en el servidor, recrea el contenedor y recompila la app con el token nuevo.
- **Zumbido de la hembrilla:** con corriente alterna zumba al activarse. La alternativa real es alimentarla con 12 V de corriente continua, verificando antes que admita DC y añadiendo un diodo de protección (1N4007).

## Licencia

[MIT](LICENSE). Úsalo y adáptalo con libertad. Ten en cuenta que controla el acceso a una puerta física: revisa la sección de seguridad antes de exponerlo en tu casa.
