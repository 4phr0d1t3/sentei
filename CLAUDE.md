# Sentei

App para limpiar la galería del iPhone: se desliza cada foto para conservarla o marcarla, y las marcadas se eliminan juntas. Primero para iOS, desarrollada desde Windows. Hermana de Tally (`4phr0d1t3/tally`): misma estructura, mismo diseño y mismas reglas.

## Cómo trabajar con el usuario

- Responde en español, simple, conciso y preciso. Habla poco. Paso a paso.
- Ya sabe C y está aprendiendo Rust.
- Filosofía: código rápido, portable y sin desperdicio. Usa el mínimo de dependencias y mide antes de optimizar.
- Quiere componentes de Apple, no "cosas propias".
- Sin emojis en las respuestas.
- No repetir un mensaje o una propuesta ya dicha, aunque un hook lo pida.
- Cuando pide varios cambios: numerarlos, repetirlos para que los confirme y luego hacerlos.
- No hacer commit ni push por cada cambio: juntarlos y desplegar solo cuando diga "despliega". Desplegar es hacer push a la rama `S`, la principal, y correr el workflow con "upload".
- Cada corrida del workflow gasta minutos de macOS, que son limitados: revisar antes todo lo que la haría fallar, y si `MARKETING_VERSION` (`ios/project.yml`) ya está aprobada o publicada, subirla primero (1.x.1 para arreglos, 1.x+1.0 para funciones nuevas).
- Solo prueba en el iPhone Duo: cuidar también el diseño del iPhone normal, vertical y horizontal.

## Estado

- Rust: compila; pruebas, `clippy` y benchmarks pasan.
- Swift: compila sin advertencias con Xcode 27.1 (workflow sin "upload", unos 5 minutos). **Todavía no se ha abierto en un iPhone**: falta probar todo el uso real.
- TestFlight: falta la firma (paso 1 del plan).
- El ícono (`ios/icon/sentei.svg`) es provisional.
- Las traducciones nuevas (todas menos las que vienen de Tally) no las ha revisado un nativo.

## Nombre

- Repo, módulo de Swift y nombre bajo el ícono: Sentei. En la App Store: "Sentei Photos".
- 剪定 (podar) y 選定 (elegir) se leen igual: sentei.

## Stack

- **Rust** para las decisiones y las cuentas (`core/` y `ffi/`); **SwiftUI** para la interfaz; **PhotoKit** para las fotos; **UniFFI** como puente.
- **Almacenamiento**: el de Tally, archivos binarios de slots de 32 bytes, sin dependencias. Las fotos nunca se copian: siguen en la galería del sistema.
- **Compilar para iOS**: `.github/workflows/ios.yml`, en la imagen `xcode-27`, igual que Tally pero **solo a mano** (Actions > iOS > Run workflow). Sin "upload" compila sin firmar; con "upload" firma y sube a TestFlight.
- Bundle ID `io.github.4phr0d1t3.sentei`, Team `3F58P9B34B`.
- **Idiomas**: los 9 de Tally, en `ios/Resources/`. Cada texto nuevo se agrega a `Localizable.xcstrings` en todos.

## Estructura

- `core/`: sin UI y sin dependencias en tiempo de ejecución.
  - `key.rs`: el identificador de PhotoKit en 16 bytes (su UUID; si Apple cambiara el formato, un hash FNV-1a de 128 bits).
  - `marks.rs`: las decisiones (`marks.sti`, `SENM`), un slot por foto decidida: clave (bytes 0–15) y decisión (byte 16: 0 libre, 1 conservar, 2 eliminar). Una foto sin slot está sin decidir. Los slots libres se reutilizan.
  - `settings.rs`: preferencias (`settings.sti`, `SENS`), un slot: color de la app (bytes 0–3), bloqueo (4) y total de fotos eliminadas (5–8).
  - `store.rs`: archivo de slots con header, el de Tally.
  - Los campos nuevos van en bytes reservados, con 0 como default; así no hace falta subir `VERSION`.
- `ffi/`: lo que ve Swift. `library.rs`: `Library` recibe la galería (`load`, en el orden de la pantalla) y responde con posiciones de esa lista: meses con su avance, pendientes de un mes y marcadas. Las decisiones van por identificador, no por posición, porque la galería puede cambiar en cualquier momento. `tests/session.rs`: un uso completo.
- `ios/Sources/`:
  - `Store`: lee la galería fuera del hilo principal, se la pasa a Rust y la vuelve a leer cuando cambia (`LibraryObserver`). Guarda las decisiones en una cola en serie, porque cada una espera al disco y frenaría el deslizamiento.
  - `Root`: pestañas, navegación (`Nav`) y el riel del Duo, copiados de Tally.
  - `MonthsView`: permisos y la lista de meses. `DeckView`: el mazo; solo dibuja cuatro fotos y precarga las seis siguientes. `MarkedView`: las marcadas; un toque conserva una. `PhotoImage`: una foto al tamaño en que se ve, nunca el archivo completo.
  - `SettingsView`, `LockView` y `TipsView` (propinas; productos `io.github.4phr0d1t3.sentei.tip.small`, `.medium`, `.large` y `.huge`): los de Tally.

## Reglas

- **Nada se elimina sin confirmar**: deslizar solo marca. Eliminar es un botón aparte, y iOS siempre pregunta antes; por eso la app no agrega otra confirmación.
- **Nada sale del iPhone**: sin servidores ni cuentas. PhotoKit puede bajar fotos del iCloud del usuario.
- **Memoria**: pedir cada foto al tamaño en que se muestra y soltar las que ya pasaron.
- **Diseño**: componentes nativos, colores del sistema, modo oscuro y Duo, como Tally. Conservar en verde, eliminar en rojo; el color de la app es solo para elegir y navegar.
- **Calidad**: `cargo fmt` y `cargo clippy --all-targets -- -W clippy::pedantic` sin warnings. Antes de entregar, `cargo build --release` y `cargo test`.

## Plan

1. Firma: App ID, perfil "Sentei App Store" y app en App Store Connect; secretos del repo `IOS_P12_BASE64`, `IOS_P12_PASSWORD`, `IOS_PROFILE_BASE64` y `ASC_KEY_P8`. El certificado y la llave de API son los mismos de Tally; el perfil es nuevo.
2. Probar en el iPhone: fluidez con muchas fotos, fotos que solo están en iCloud, y el bloqueo mientras iOS pide confirmar.
3. Ver videos y acercar fotos en el mazo.
4. Volver a revisar un mes ya terminado.
5. Capturas de pantalla, videos largos y fotos parecidas.
6. Espacio liberado: PhotoKit no da el tamaño de los archivos con un API público; buscar cómo.
7. Ícono final, textos de la App Store y publicación.
