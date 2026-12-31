# App Store page for Slow Film

The text and settings for the App Store page. Each heading is a field in App Store Connect, with Apple's limit in brackets.

The brand this follows is in `Brand/README.md`. Apple's rules say names, subtitles and screenshots must not mention price, so "free" appears only in the promotional text and the description.

## Name (30 characters)

Slow Film

## Subtitle (30 characters)

Grainy film photos, no editing

## Promotional text (170 characters)

Photos your phone can't take by itself. Pick a film, shoot, and watch it develop. Real grain, no editing, no subscription.

## Description (4,000 characters)

Your phone makes every photo sharp, bright and a little too perfect. Slow Film doesn't.

Pick a film. Take the photo. Watch it develop. What comes out has grain, colour and character, and it needs no editing.

Slow Film is free. It has no subscription, no adverts and no account.

THE LOOK

14 films, each with its own colour, contrast and grain. Some are warm, some are cold, some are loud, and 4 are black and white. They are our own recipes, so you have not shot them before.

The viewfinder shows the film as you shoot.

NO EDITING

A photo is finished when it develops. It goes straight to your Photos library.

NOT PROCESSED BY YOUR PHONE

Slow Film takes the raw picture from the camera, before the phone sharpens and smooths it. The film does the rest. No AI.

ROLLS OF 12

Your photos gather in rolls of 12, like a short roll of film. Each roll is laid out as one sheet, in the order you shot it.

Slow Film keeps every negative. Change your mind later, and develop a photo again in a different film.

ALWAYS READY

Open Slow Film from the Lock Screen, Control Centre, the Action button or Camera Control. Press a volume button to shoot. Photos you take while the phone is locked develop when you unlock.

IF YOU WANT MORE CONTROL

- a meter that shows ISO, shutter time, aperture and light level
- exposure compensation in thirds of a stop
- zoom buttons for the lenses on your iPhone, with extra crops a tap away
- RAW capture, with ProRAW as an option
- a selfie camera with a mirrored preview

PRIVATE

Slow Film collects no data. Your photos stay on your iPhone and in your Photos library. The app does not connect to the internet.

FOR EVERYONE

Slow Film works with VoiceOver. Every control has a spoken name, and the app says when a photo is saved.

OPEN SOURCE

The code is public, under the MIT licence.

## Keywords (100 characters, commas, no spaces)

camera,grain,grainy,analog,analogue,vintage,retro,35mm,raw,unedited,photo,roll,negative,cinema,mono

## What's New in This Version (4,000 characters)

The first version of Slow Film.

## URLs

- support URL: https://github.com/crukundo/slowfilm/issues
- marketing URL: https://slowfilmcamera.pages.dev/
- privacy policy URL: https://github.com/crukundo/slowfilm/blob/main/PRIVACY.md

## Settings

- primary category: Photo & Video
- secondary category: none
- price: free
- age rating: 4+, with "none" for every content question
- copyright: 2026 Indeginus Stackworks Limited
- content rights: the app holds no third-party content

## App privacy

Answer "No, we do not collect data from this app". The page then shows "Data Not Collected".

## Notes for App Review (4,000 characters)

On 30 December 2026 App Review asked for more information under guideline 2.1. These notes answer each point Apple listed. The screen recording goes in the attachment field beside the notes.

No sign-in is needed. Slow Film has no accounts, no adverts, no paid content and no In-App Purchase.

PURPOSE AND AUDIENCE

Slow Film is a film camera for iPhone. You pick 1 of 14 films and take a photo. The app develops it with that film's colour, contrast and grain, then saves it to the Photos library.

The problem it solves: iPhone photos come out sharp, bright and alike, and a film look usually takes editing or a subscription. Slow Film gives that look when you press the shutter, with no editing.

It is for anyone who likes the look of film photos, from casual phone photographers to people who shoot real film.

HOW TO USE THE APP

No login details or sample files are needed.

1. Open the app and allow the camera.
2. Swipe the row of film labels under the viewfinder and tap a film. The viewfinder shows that film.
3. Press the shutter button or a volume button. Allow adding to Photos when asked. The photo develops and saves to Photos.
4. Tap the square button at the bottom left to open the contact sheets. Photos gather in rolls of 12. Each roll has a button to share it and a button to save it as 1 picture.
5. Tap a frame. Under "Develop again", tap another film, then tap "Save to Photos".
6. At the top of the frame screen, the share button opens the iOS share sheet and the delete button removes the frame's negative.

Flash, exposure compensation and settings sit above the viewfinder. Swipe up or down on the picture to adjust exposure. The zoom buttons sit below the film dial, with the selfie camera button at the bottom right.

The app includes a Lock Screen camera, built with Apple's LockedCameraCapture framework. To try it, add the Slow Film control to the Lock Screen, lock the phone and press the control. Photos taken there develop when the phone is unlocked and the app opens. The same control works in Control Centre and on the Action button.

The app captures RAW photos, so it needs a real iPhone. In the simulator it shows a sample scene.

EXTERNAL SERVICES

None. The app does not connect to the internet. It has no analytics, no third-party SDKs and no AI services. It uses only Apple frameworks on the device: AVFoundation, Core Image, Metal, Photos, WidgetKit, App Intents and LockedCameraCapture.

The app has no feed, comments or profiles. A photo leaves the app only when the user saves it to Photos or sends it through the iOS share sheet.

REGIONS

The app works the same in every country and region. It is in English only.

REGULATED INDUSTRY AND THIRD-PARTY MATERIAL

The app is not in a regulated industry. The 14 films are our own recipes with our own names. The font, IBM Plex Mono, comes under the SIL Open Font License 1.1. The sample scene shown in the simulator is a public-domain (CC0) photo. The app's code is public under the MIT licence at https://github.com/crukundo/slowfilm.

IN-APP PURCHASE

None. The app is free and nothing in it can be bought.

## Screenshots

App Store Connect needs iPhone screenshots at 1320 by 2868 pixels. The 4 in `AppStore/screenshots` are that size, with no transparency. They are plain app screens with no headline.

1. `1-camera.png`: the camera screen, with Marigold 200 chosen
2. `2-contact-sheet.png`: roll 1, 12 of 12 frames, each in a different film
3. `3-frame.png`: frame 6 in Prism 50, with the films to develop it again in
4. `4-black-and-white.png`: the camera screen in Newsprint 400

Search results show only the first 3, so those are 3 different screens.

They come from the iPhone 17 Pro Max simulator and show its sample scene, a public domain photo of a lake.
