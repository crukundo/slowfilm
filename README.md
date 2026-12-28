# Slow Film

Shoot slower. See the light. Keep the grain.

Slow Film is a film camera for iPhone that develops RAW photos through film stock recipes. It is free and has no subscription.

This repository holds 3 things:

- FilmKit, the develop pipeline
- a Mac command-line tool for testing stocks on photo files
- the iPhone camera app

## What the pipeline does

1. Decodes a RAW file without Apple's tone curve, local tone mapping or heavy sharpening.
2. Meters the frame and sets exposure.
3. Adds lens vignette to the scene light.
4. Adds a light leak and a date stamp to the scene light, if you ask for them. The stock then colours them.
5. Adds halation and diffusion to the scene light.
6. Applies the film stock's colour and tone response.
7. Adds grain sized to a 36 mm frame.
8. Adds a white or black border, if you ask for one.
9. Saves a Display P3 HEIC or JPEG with the capture details and the stock name.

JPEG and HEIC photos also work as input. RAW gives better results.

## Try it

You need a Mac with Xcode 26 or later.

```
swift build -c release
.build/release/slowfilm stocks
.build/release/slowfilm sheet Samples/iphone12pro.dng
.build/release/slowfilm develop Samples/iphonexs.dng --stock newsprint-400
.build/release/slowfilm develop Samples/iphonexs.dng --leak --date --border white --seed 4
swift test
```

Results go to the `Output` folder. Run `slowfilm` with no arguments to see every option.

## Run the iPhone app

1. Open `App/SlowFilm.xcodeproj` in Xcode.
2. Select the SlowFilmApp target, open Signing & Capabilities and choose your team.
3. Change the bundle identifier if Xcode says `app.slowfilm.camera` is taken.
4. Choose your iPhone as the destination and press Run.

The simulator has no camera. There the app shows a sample scene and develops that, so you can still try every screen.

The project file is generated from `App/project.yml`. After adding or removing source files, run `xcodegen generate` in the `App` folder.

### What the app does

- draws the viewfinder through the chosen film stock, so you see the look as you shoot
- shows each film stock as a label, with a paper white ring around the chosen one
- shows the camera's meter reading: ISO, shutter time, aperture and EV
- sets exposure compensation in thirds of a stop
- offers each real lens by focal length, plus cropped lengths such as 28, 35 and 48 mm
- switches to the selfie camera, with cropped lengths of its own
- saves selfies mirrored, as the viewfinder shows them, unless you turn that off
- develops each photo to the brightness the viewfinder showed when you pressed the shutter
- rolls off bright areas, such as a window behind the subject, to the level the viewfinder showed
- captures Bayer RAW, with ProRAW as an option
- develops each frame through the chosen stock and saves it to Photos
- shows each new photo as a negative on the contact sheet button, until the photo is developed
- keeps every negative, so you can develop a frame again in another stock
- lets you swipe from frame to frame, with each frame's lens, ISO, shutter, aperture and light level under the photo
- lays frames out as contact sheets, 36 to a roll, in the order you shot them
- shows a whole roll at once, or larger frames when you pinch out
- adds a finish to new photos if you turn one on: a light leak, a date stamp, or a white or black border
- gives every photo its own light leak, and keeps that leak each time you develop the frame again
- stamps the date in the order your region writes it, in the corner, as a compact camera does
- lets you add, change or remove a frame's finish later, because the negative has none
- shows contact sheets without borders, as a sheet shows the film and not the print
- marks a finished roll: when you open its contact sheet, all 36 frames develop from negatives
- works with VoiceOver: every control has a spoken name, and the app says when a photo is saved or a roll is finished

The viewfinder uses the camera's video feed and the saved photo uses RAW, so the viewfinder is a close guide, not an exact match.

## Film stocks

The 14 stocks in `Sources/FilmKit/Stocks.swift` are original recipes with our own names. Each recipe is plain data: contrast, highlight roll-off, black density, layer sensitivity, tints, grain and halation. Change a number, run `slowfilm sheet` and compare.

## Layout

- `Sources/FilmKit`: the pipeline, shared by the Mac tool and the iPhone app
- `Sources/slowfilm`: the Mac command-line tool
- `App`: the iPhone app
- `Brand`: the app icon drawings
- `Tests/FilmKitTests`: checks on the film curve and grain strength
- `Samples`: 2 public-domain (CC0) iPhone RAW files from raw.pixls.us

## Brand

- the name is Slow Film, written as SLOW FILM in spaced capitals for the wordmark
- the icon is a film leader, the tapered start of a roll, in soft black on amber
- the colours are amber `#F5A63A`, soft black `#131110` and paper white `#F4EFE6`
- each film stock has a label in its own colour, drawn in code in `App/SlowFilm/Views/FilmLabel.swift`
- a mark on the label shows the film family: a cut corner for negative, a frame for slide, perforations for cinema and a scale of greys for mono
- the wordmark, readouts and edge print use IBM Plex Mono, and body text uses the system font

IBM Plex Mono is copyright IBM Corp. and comes under the SIL Open Font License 1.1. The licence is in `App/SlowFilm/Resources/Fonts/OFL.txt`.

## Licence

The code is under the MIT licence. See `LICENSE`.

The sample scene in the app, `App/SlowFilm/Resources/SimulatorScene.jpg`, is made from the public-domain (CC0) file `Samples/iphonexs.dng`.
