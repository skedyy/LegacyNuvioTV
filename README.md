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
[x] Multiples Idiomas

[ ] Mejor implementacion VLC

[ ] Plugins Javascript de Nuvio

[ ] Mas streams HTTP funcionales

[x] Descargas 

 
## Dependencias

1. **MobileVLCKit.framework** colocado en dos carpetas del proyecto:
   - `libs-ios8/MobileVLCKit.framework/*` (build del iPad mini 1 cocoaPods 3.5.1)
   - `libs-ios12/MobileVLCKit.framework/*` (build del iPhone cocoaPods 3.7.5)

   Sin estas carpetas el build se detiene con un mensaje de error.
   
  [Descarga iPhone iOS min 12.4](https://download.videolan.org/pub/cocoapods/prod/MobileVLCKit-3.7.5-a213fd11-6de05adc.tar.xz)

  [Descarga iPad mini 1 iOS min 8.4](https://download.videolan.org/pub/cocoapods/prod/MobileVLCKit-3.5.1-34408b84-e9eceaed.tar.xz)
   

## Compilar

Este proyecto esta pensado y fue hecho con las herramientas de theos, necesitaras instalarlas para los siguientes comandos: 

[Descarga Theos](https://theos.dev/docs/installation)

SDK iPhoneOS9.3 para armv7 (ios 8)

SDK iPhoneOS12.4 para arm64 (ios 12)

```sh
# iPhone (arm64, iOS 12)
make package TARGET_DEVICE=iphone

# iPad mini 1 (armv7, iOS 8)
make package TARGET_DEVICE=ipad
```

## Notas

- Los metadatos vienen de Cinemeta (`v3-cinemeta.strem.io`).
- Solo se usan APIs disponibles en iOS 8.
