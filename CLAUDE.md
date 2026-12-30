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
- Swift: compila sin advertencias con Xcode 27.1 (workflow sin "upload", unos 5 minutos).
- App Store: 1.0 publicada el 22 de diciembre de 2026 como "Sentei Photos". La 1.1.0 se desplegó a TestFlight el 30 de diciembre de 2026: botones opcionales para conservar y marcar, colores legibles y Reducir movimiento; falta verla en el iPhone.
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
  - `settings.rs`: preferencias (`settings.sti`, `SENS`), un slot: color de la app (bytes 0–3), bloqueo (4), total de fotos eliminadas (5–8), opciones de un byte (`Flag`, 9–15: orden, filtros, mostrar las decididas y ajustes del mazo; 21: esconder la tira; 22: botones para conservar y marcar) y el último mes abierto (16–20).
  - `albums.rs`: el uso de cada álbum dentro de Sentei (`albums.sti`, `SENA`), un slot por álbum usado: clave (0–15), fotos agregadas (16–19) y último uso en segundos (20–27). Ordena: primero el último usado, luego los más usados, al final los nunca usados en el orden de Fotos. Lo que se agrega desde la app Fotos no cuenta: iOS no dice cuándo.
  - `pairs.rs`: los pares de fotos ya comparados para "Parecidas" (`pairs.sti`, `SENP`), un slot por par: clave de los dos identificadores (0–15) y si se parecen (16: 1 sí, 2 no).
  - `store.rs`: archivo de slots con header, el de Tally.
  - Los campos nuevos van en bytes reservados, con 0 como default; así no hace falta subir `VERSION`.
- `ffi/`: lo que ve Swift. `library.rs`: `Library` recibe la galería (`load`, en el orden de la pantalla) y responde con posiciones de esa lista: meses con su avance, fotos de un mes o de una lista de identificadores (colecciones y álbumes, con `progress`), marcadas (y su número, `marked_count`, barato para cada decisión), el orden de los álbumes (`album_used`, `album_order`) y los pares parecidos (`pairs`, `set_pairs`). Reiniciar (un mes, una lista o todo) solo olvida las conservadas: las marcadas siguen marcadas. Las decisiones van por identificador, no por posición, porque la galería puede cambiar en cualquier momento. `tests/session.rs`: un uso completo.
- `ios/Sources/`:
  - `Store`: lee la galería fuera del hilo principal, se la pasa a Rust y la vuelve a leer cuando cambia (`LibraryObserver`), una lectura a la vez: los cambios que llegan mientras lee se juntan en una sola lectura más. Guarda las decisiones en una cola en serie, porque cada una espera al disco y frenaría el deslizamiento.
  - `Root`: pestañas (Fotos, Colecciones, Marcadas, Ajustes), navegación (`Nav`) y el riel del Duo, copiados de Tally. En el riel van también los interruptores de orden (`arrow.up.arrow.down`) y de esconder lo terminado (ojo), encendidos con el color de la app, y el botón de nuevo álbum; fuera del Duo, en la barra. Al cambiar de pestaña, lo decidido se muestra antes de dibujarla y sin animación, para que nada se mueva al entrar. La pestaña que se deja vuelve a empezar desde arriba, menos si tiene un mazo abierto: ese se queda (`tabShown`: escondido, su video se pausa y su hoja de álbumes se cierra; al volver quita las fotos eliminadas y muestra lo decidido en otra pestaña). El número de marcadas (`Store.markedCount`) cambia con cada decisión.
  - `Collections`: `PhotoSet` (recientes, tipos, "Sin álbum" y los álbumes del usuario) y su pestaña, con tarjetas (`CoverCard`, también la de los meses) y filas de álbum. Entre los tipos, "Parecidas" y "Videos largos" (de un minuto o más, el más largo primero). `Store.readCollections` cuenta su avance fuera del hilo principal, y solo si algo cambió desde la última vez (decisiones, la galería o un álbum).
  - `Similar`: las fotos parecidas. Compara cada foto con la anterior si se tomaron a menos de un minuto, con Vision (`VNGenerateImageFeaturePrintRequest`, distancia menor a 0.5) sobre una copia chica que ya esté en el iPhone; sin capturas de pantalla. Guarda cada par comparado en `pairs.sti`, así que solo compara las fotos nuevas; la primera búsqueda de todas es lenta, y en cada arranque su tarjeta aparece al terminar. Los grupos quedan juntos en el mazo.
  - `MonthsView`: permisos y los meses en tarjetas por año, con orden y filtro; el último mes a medias dice "Continuar". La portada de cada mes, colección o álbum es su primera foto sin decidir (si ya están todas, la primera). `DeckView` (`DeckSource`: un mes o un `PhotoSet`): el mazo. Conservar y marcar son deslizar; en Ajustes se pueden encender dos botones (`decideButtons`, apagados al inicio), cada uno del lado hacia donde se desliza; hacia arriba manda la foto al final sin decidirla, y eso no se guarda. La primera vez lo explica un consejo de TipKit (`SwipeTip`) sobre la foto, que se va al deslizar. En la barra, el título con su avance y la fecha de la foto; tocarlo abre un menú con reiniciar. A la derecha, revolver y el ojo (`HideDecidedButton`): encendido, cada foto decidida sale del mazo y de la tira, y deshacer la regresa; apagado se ven todas. En el Duo van en el riel (revolver por `Nav.deckCommand`). Sus ajustes (`DeckSettingsSections`) están en Ajustes. Dos dedos (o doble toque) hacen crecer la foto fuera de su tarjeta, hacia el punto entre los dedos (o el del toque), sobre toda la pantalla con el fondo oscuro, hasta 4 veces; grande, un dedo la mueve y deslizar no decide. Mostrar u ocultar las decididas no mueve del lugar. Los videos llevan su duración, también el de arriba. Las Live Photos de arriba se reproducen al mantener el dedo (`PHLivePhotoView`, con su distintivo). Los GIF de arriba (y los de Marcadas en grande) se mueven solos (`AnimatedImage`: ImageIO y `UIImageView`, los cuadros al tamaño en que se ven, hasta 32 MB por GIF); todos llevan el distintivo "GIF". Con VoiceOver, la foto tiene las acciones conservar, marcar y revisar después. Botones: deshacer, favorita y álbumes; en horizontal, en columna al costado. Abajo, la tira con todo el mazo: moverla o tocar una foto la pone arriba sin cambiar el orden; las decididas llevan un punto verde o rojo y se pueden volver a decidir; se esconde con su flecha (se recuerda). Al decidir pasa a la siguiente sin decidir, y al final vuelve a las que se saltaron. Las fotos de atrás se ven más oscuras. Solo dibuja cuatro fotos y precarga las seis siguientes; los videos se reproducen con el reproductor del sistema, con sonido aunque el iPhone esté en silencio (`AVAudioSession` `.playback`, como Fotos); si se silencia uno, los siguientes empiezan en silencio. Álbumes, a elegir en Más ajustes: una fila debajo de la foto (como Slidebox; el primero crea uno nuevo) o una hoja del sistema en la mitad de abajo, con búsqueda, que deja la foto arriba y se puede seguir deslizando; en horizontal con poca altura iOS abriría la hoja completa, así que ahí va la fila. Los álbumes van en el orden de `albums.rs`. Un toque agrega la foto al álbum y, si así se eligió, la conserva y pasa a la siguiente; deshacer también la saca. Los álbumes donde ya está la foto van marcados (palomita, llenos con el color de la app); tocar uno la saca de ese álbum, y deshacer la regresa. Arriba a la izquierda de la foto, una cápsula con el álbum donde está ("Viajes", o "Viajes +2" si está en más). Agregar a un álbum no cambia la foto, así que iOS no pregunta. Al terminar dice cuántas conservaste y marcaste ahí, y ofrece el siguiente mes pendiente y ver las marcadas. `MarkedView`: las marcadas; un toque abre una en grande (`MarkedPhotoView`, se pasa de una a otra) y mantener el dedo la conserva; su número va en la pestaña y en el botón de eliminar. `PhotoImage`: una foto al tamaño en que se ve, nunca el archivo completo; en las grandes (y en el video de arriba), una cápsula abajo dice que baja de iCloud, con su avance (`progressHandler`), o que no pudo. La lista de meses empieza con el avance de toda la galería.
  - `SettingsView`, `LockView` y `TipsView` (propinas; productos `io.github.4phr0d1t3.sentei.tip.small`, `.medium`, `.large` y `.huge`): los de Tally.

## Reglas

- **Nada se elimina sin confirmar**: deslizar solo marca. Eliminar es un botón aparte, y iOS siempre pregunta antes; por eso la app no agrega otra confirmación.
- **Nada sale del iPhone**: sin servidores ni cuentas. PhotoKit puede bajar fotos del iCloud del usuario.
- **Memoria**: pedir cada foto al tamaño en que se muestra y soltar las que ya pasaron.
- **Diseño**: componentes nativos, colores del sistema, modo oscuro y Duo, como Tally. Conservar en verde, eliminar en rojo; el color de la app es solo para elegir y navegar.
- **Legibilidad** (30 de diciembre de 2026, lo pidió el usuario): para textos, montos y botones, `Look.green` y `Look.red` en vez de los del sistema: más oscuros en modo claro (4.5:1 o más sobre blanco), los del sistema en modo oscuro. Sobre un color, `color.ink`: blanco o negro, el que se lea; el azul del sistema se queda con blanco. Con VoiceOver, un color se dice con `color.spoken`.
- **Reducir movimiento**: `animate` en vez de `withAnimation`, y `Motion.calm` en `.animation(_:value:)`.
  En el mazo, las fotos se desvanecen en su lugar (`Motion.fade`).
- **Calidad**: `cargo fmt` y `cargo clippy --all-targets -- -W clippy::pedantic` sin warnings. Antes de entregar, `cargo build --release` y `cargo test`.

## Plan

1. Probar en el iPhone: fluidez con muchas fotos, fotos que solo están en iCloud, y el bloqueo mientras iOS pide confirmar.
2. Ajustar con fotos reales la distancia de "Parecidas".
3. Espacio liberado: PhotoKit no da el tamaño de los archivos con un API público; buscar cómo.
4. Ver el ícono Liquid Glass en el iPhone y ajustarlo.
5. ✅ Publicar la 1.0. Los textos de la tienda, la nota para el revisor y las propinas están en `appstore.md` (9 idiomas, con sus límites revisados); la política de privacidad es `PRIVACY.md` (su enlace de GitHub en la rama `S`).
