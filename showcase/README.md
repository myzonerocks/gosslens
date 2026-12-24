# Showcase

The film and the loops the [root README](../README.md) opens with. They show what people can build
with Gosslens: a camera app, a shop, a game, a security system, a robot.

| File | What it shows |
|---|---|
| [gosslens.webp](gosslens.webp) | The whole film, as it plays in the README |
| [gosslens.mp4](gosslens.mp4) | The same film, sharper, for a post, a talk or a slide |
| [faces.webp](faces.webp) | Faces that change on a live call |
| [try-on.webp](try-on.webp) | Glasses, earrings, pearls, clothes, hair and makeup on one person |
| [play.webp](play.webp) | A game steered by leaning your head |
| [ar.webp](ar.webp) | A creature that lives in a real room and passes behind the dog |
| [watch.webp](watch.webp) | An entrance camera: outlines, hidden faces, poses, cut-outs |
| [robot.webp](robot.webp) | A carrier that sees a person and goes around |

## What is real in them

This is a made film, not a recording of a phone. The people are digital characters, so nobody's face
was used, and the looks, labels and routes were rendered for the film rather than returned by the
engine.

What they show is what the engine is for, and each has a call behind it:

| In the film | In Gosslens |
|---|---|
| Elf, goblin and glam | Face mesh, reshape, makeup, hair colour and models pinned to the face, in the [lens format](../docs/LENS-FORMAT.md) |
| Glasses, earrings, necklace, cardigan | Models on named face points with a head occluder and physics, and the clothing mask |
| The dragon | World anchors, a ground plane, shadows and a depth occluder |
| Outlines, pose, hidden faces, cut-outs | Segmentation, body pose, and redaction, in the [API](../docs/API.md) |
| The robot's route | A distance with its uncertainty, and a walkable path over a world mesh |

[PARITY.md](../docs/PARITY.md) says what is proven on which platform today. Read it before you
promise anything to anyone.

## Credits

The people, the dogs and their movement come from the
[Microsoft Rocketbox Avatar Library](https://github.com/microsoft/Microsoft-Rocketbox), copyright
Microsoft Corporation, used under the MIT License. Their creature looks, jewellery and makeup were
made for this film.

## Changing them

Keep each file under the size the source gate allows, and keep the folder to finished pieces: the
gate lets a tracked WebP in here and nowhere else. If a claim in a scene stops being true, change
the scene.
