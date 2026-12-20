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
- TestFlight: firma y secretos listos; 1.0.0 (2) subida el 19 de diciembre de 2026.
- El ícono (`ios/icon/sentei.svg`): tres cartas sobre crema, la verde (conservar) a la derecha, la roja (eliminar) a la izquierda y una gris en fila. `ios/AppIcon.icon` son sus capas para el Liquid Glass de iOS 26 (un `icon.json` escrito a mano, con colores `extended-srgb:` y no `srgb:` o Xcode no lo lee, y un SVG por capa, sin sombras ni bordes: los pone iOS). `AppIcon-1024.png` se exporta del SVG, en RGB sin transparencia.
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
  - `settings.rs`: preferencias (`settings.sti`, `SENS`), un slot: color de la app (bytes 0–3), bloqueo (4), total de fotos eliminadas (5–8), opciones de un byte (`Flag`, 9–15: orden, filtros, mostrar las decididas y ajustes del mazo) y el último mes abierto (16–20).
  - `store.rs`: archivo de slots con header, el de Tally.
  - Los campos nuevos van en bytes reservados, con 0 como default; así no hace falta subir `VERSION`.
- `ffi/`: lo que ve Swift. `library.rs`: `Library` recibe la galería (`load`, en el orden de la pantalla) y responde con posiciones de esa lista: meses con su avance, fotos de un mes o de una lista de identificadores (colecciones y álbumes, con `progress`) y marcadas. Reiniciar (un mes, una lista o todo) solo olvida las conservadas: las marcadas siguen marcadas. Las decisiones van por identificador, no por posición, porque la galería puede cambiar en cualquier momento. `tests/session.rs`: un uso completo.
- `ios/Sources/`:
  - `Store`: lee la galería fuera del hilo principal, se la pasa a Rust y la vuelve a leer cuando cambia (`LibraryObserver`), una lectura a la vez: los cambios que llegan mientras lee se juntan en una sola lectura más. Guarda las decisiones en una cola en serie, porque cada una espera al disco y frenaría el deslizamiento.
  - `Root`: pestañas (Fotos, Colecciones, Marcadas, Ajustes), navegación (`Nav`) y el riel del Duo, copiados de Tally. En el riel van también el menú de ordenar y filtrar y el botón de nuevo álbum.
  - `Collections`: `PhotoSet` (recientes, tipos, "Sin álbum" y los álbumes del usuario) y su pestaña, con tarjetas (`CoverCard`, también la de los meses) y filas de álbum. `Store.readCollections` cuenta su avance fuera del hilo principal.
  - `MonthsView`: permisos y los meses en tarjetas por año, con orden y filtro; el último mes a medias dice "Continuar". `DeckView` (`DeckSource`: un mes o un `PhotoSet`): el mazo; en la barra, el título con su avance y la fecha de la foto; revolver, menú con mostrar las ya decididas, reiniciar y "Más ajustes" (`DeckSettings`: conservar al hacer favorita o al agregar a un álbum; álbumes en fila o en lista al costado); favorita, álbumes y compartir; tira con las siguientes (un toque la trae arriba); los videos se reproducen con el reproductor del sistema; solo dibuja cuatro fotos y precarga las seis siguientes; la fecha va en la barra; hacia arriba (o el botón del reloj) manda la foto al final sin decidirla, y eso no se guarda; en horizontal los botones van en columna al costado; conservar y marcar son más grandes que deshacer y después. Debajo de la foto, una fila de álbumes (como Slidebox): un toque la agrega al álbum, la conserva y pasa a la siguiente; el primero crea un álbum nuevo con la foto. Deshacer también la saca del álbum. Agregar a un álbum no cambia la foto, así que iOS no pregunta. Al terminar ofrece el siguiente mes pendiente. `MarkedView`: las marcadas; un toque abre una en grande (`MarkedPhotoView`, se pasa de una a otra) y mantener el dedo la conserva; su número va en la pestaña y en el botón de eliminar. `PhotoImage`: una foto al tamaño en que se ve, nunca el archivo completo; en las grandes avisa si sigue bajando de iCloud o si no pudo. La lista de meses empieza con el avance de toda la galería.
  - `SettingsView`, `LockView` y `TipsView` (propinas; productos `io.github.4phr0d1t3.sentei.tip.small`, `.medium`, `.large` y `.huge`): los de Tally.

## Reglas

- **Nada se elimina sin confirmar**: deslizar solo marca. Eliminar es un botón aparte, y iOS siempre pregunta antes; por eso la app no agrega otra confirmación.
- **Nada sale del iPhone**: sin servidores ni cuentas. PhotoKit puede bajar fotos del iCloud del usuario.
- **Memoria**: pedir cada foto al tamaño en que se muestra y soltar las que ya pasaron.
- **Diseño**: componentes nativos, colores del sistema, modo oscuro y Duo, como Tally. Conservar en verde, eliminar en rojo; el color de la app es solo para elegir y navegar.
- **Calidad**: `cargo fmt` y `cargo clippy --all-targets -- -W clippy::pedantic` sin warnings. Antes de entregar, `cargo build --release` y `cargo test`.

## Plan

1. Probar en el iPhone: fluidez con muchas fotos, fotos que solo están en iCloud, y el bloqueo mientras iOS pide confirmar.
2. Acercar fotos en el mazo.
3. Videos largos y fotos parecidas.
4. Espacio liberado: PhotoKit no da el tamaño de los archivos con un API público; buscar cómo.
5. Ver el ícono Liquid Glass en el iPhone y ajustarlo; textos de la App Store y publicación.
