# LegacyNuvioTV

Cliente de streaming para iOS escrito en Objective-C (ARC), basado en NuvioTV compatible con addons HTTP para stremio y pensado para dispositivos antiguos con IOS:
Unicamente probado en: (son los unicos dispositivos que tengo)
- **iPad mini 1** (armv7, iOS 8.0+) con `libs-ios8`
- **iPhone 6 y posteriores** (arm64, iOS 12.0+) con `libs-ios12`

## Funciona en el ultimo commit 

- Algunos streams HTTP
- Subtitulos Integrados y externos (no addons de subtitulos pero planeados)
- Varias pistas de audio
- Cuenta de nuvio mediante nuvio.tv/link
- Sincronizacion con cuenta de Nuvio ( Biblioteca,Progreso, Historial, Listas, Colecciones y addons)
- Reproduccion con reproductor nativo de IOS y MobileVlcKit (no tan buena implementacion)


## Funciones planeadas para la build stable
[ ] Multiples Idiomas
[ ] Mejor implementacion VLC
[ ] Plugins Javascript de Nuvio
[ ] Mas streams HTTP funcionales
[ ] Descargas 
 
## Dependencias

1. **MobileVLCKit.framework** colocado en dos carpetas del proyecto:
   - `libs-ios8/MobileVLCKit.framework` (build del iPad mini 1)
   - `libs-ios12/MobileVLCKit.framework` (build del iPhone)

   Sin estas carpetas el build se detiene con un mensaje de error.

## Compilar

```sh
# iPhone (arm64, iOS 12)
make package

# iPad mini 1 (armv7, iOS 8)
make package TARGET_DEVICE=ipad
```

## Notas

- Los metadatos vienen de Cinemeta (`v3-cinemeta.strem.io`).
- Solo se usan APIs disponibles en iOS 8.
