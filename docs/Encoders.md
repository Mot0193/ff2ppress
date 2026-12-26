Here you'll find a list of FFmpeg encoders that FF2ppress supports, as well as the presets you can set for each encoder. Some encoders may come with extra ffmpeg parameters that the script sets automatically, they are listed here too. You can overwrite these extra parameters by [specifying them again](Parameters.md#passing-other-ffmpeg-arguments).

The default video encoder is `libx265` with the `medium` preset, and the default audio encoder is `libopus` at `128`k bitrate. See the relevant [parameters](Parameters.md) for changing encoders, presets, and the audio bitrate.

Encoders and video formats are complicated, there's no easy answers for questions such as "Whats the best encoder". That question depends on your use case, your hardware, your own subjective judgment when it comes to quality and encode times, and even the capabilities of the devices expected to play your videos (for example AV1 videos can struggle to play on old-ish or weaker smartphones). I recommend trying out different encoders and their presets to come up with your own conclusion. If you want to learn more about media encoding, I recommend checking out [codecs.wiki](https://codecs.wiki/docs/video/AVC).

While most modern services and apps support all of these video and audio formats, it may not always be the case. For example, last time I checked Whatsapp only supports H.264 video and AAC audio, meanwhile Discord supports everything here.

# Software Video Encoders
Software encoders use the CPU for encoding, which _can_ make them slower than hardware encoders, but they don't require dedicated hardware (such as a GPU with hardware encoding), they have a lot more room for quality, tweaking settings, and are better suited for targeting specific file sizes.

> [!NOTE]
> The default presets for most encoders were chosen for a higher video quality in mind, but may be a little slow depending on your CPU. You may want to try out faster presets.

## libx265
Encodes videos in the H.265 (or HEVC) format.

Valid presets: `ultrafast`, `superfast`, `veryfast`, `faster`, `fast`, `medium`, `slow`, `slower`, `veryslow`, `placebo`.\
Default preset (if no preset is specified): `medium`
Extra FFmpeg parameters: `-x265-params no-slow-firstpass=1`

## libx264
Encodes videos in the H.264 (or AVC) format.

Valid presets: `ultrafast`, `superfast`, `veryfast`, `faster`, `fast`, `medium`, `slow`, `slower`, `veryslow`, `placebo`.\
Default preset (if no preset is specified): `slower`

## libsvtav1
Encodes videos in the AV1 format.

Valid presets: `11` through `0`, where 0 is the slowest and 11 is the fastest\
Default preset (if no preset is specified): `5`\
Extra FFmpeg parameters: `-svtav1-params tf-strength=0:enable-variance-boost=1:tile-columns=N:tile-rows=N`*

> [!NOTE]
> *FF2ppress implements it's own automatic tiling behavior for libsvtav1 and  libaom-av1. Number of tiles can vary depending on the output video resolution. As a reminder, you can always overwrite the script's automatic parameters, in this case by [adding your own](Parameters.md#passing-other-ffmpeg-arguments) `-svtav1-params tile-columns=0:tile-rows=0` to disable tiles (or using [-params](Parameters.md#-encoderparameters-alias--params)).

## libaom-av1
Encodes videos in the AV1 format.

Valid presets: `8` through `0`, where 0 is the slowest and 6 is the fastest*\
Default preset (if no preset is specified): `6`\
Extra FFmpeg parameters: `-tile-columns N -tile-rows N`**

> [!TIP]
> For most use cases it's recommended to use the faster libsvtav1 instead of libaom-av1, though libaom-av1 may be better at targeting very low bitrates (<1000kbps~)

> [!IMPORTANT]
> *From testing, presets 6 through 8 seem to all yield the same encoding speed and quality, at least with 2-pass enabled.

> [!NOTE]
> Libaom-av1 doesn't actually have "presets", instead it uses a "cpu-used" parameter. For the purposes of this script "cpu-used" can be considered a preset, so you can use FF2ppress's -cvpreset parameter.
> 
> **FF2ppress implements it's own automatic tiling behavior for libsvtav1 and  libaom-av1. Number of tiles can vary depending on the output video resolution. As a reminder, you can always overwrite the script's automatic parameters, in this case by [adding your own](Parameters.md#passing-other-ffmpeg-arguments) `-tile-columns 0 -tile-rows 0` to disable tiles.

## libvpx-vp9
Encodes videos in the VP9 format.

Valid presets: `8` through `-8`, where -8 is the slowest and 4 is the fastest*\
Default preset (if no preset is specified): `4`

> [!IMPORTANT]
> *With 2-pass enabled, libvpx-vp9 is actually slower on presets 5 and above, so it's not recommended to use them.

> [!NOTE]
> Libvpx-vp9 doesn't actually have "presets", instead it uses a "cpu-used" parameter. For the purposes of this script "cpu-used" can be considered a preset, so you can use FF2ppress's -cvpreset parameter.

# Hardware Video Encoders
> [!NOTE]
> Hardware encoders lack a true 2-pass mode, so FF2ppress will only do 1 pass. This _may_ make hardware encoders more prone to overshooting the file size target, which will make the script [try again](Parameters.md#-retryencodingiftargetnotmet-alias--retry-bool). Is it still 1-pass if you have to try twice most of the time anyway? Who can say! One could experiment with using CBR (constant bitrate) rate control over the default VBR (variable bitrate) by using the [FFmpeg parameter](Parameters.md#passing-other-ffmpeg-arguments) `-rc cbr`, but it may not always prevent overshooting, and theres quality stability concerns with using CBR.

## NVENC (Nvidia)
NVENC is the hardware encoder some Nvidia GPUs have. [Depending on your GPU](https://developer.nvidia.com/video-encode-decode-support-matrix), FF2ppress supports the following encoders:
- `h264_nvenc`
- `hevc_nvenc`
- `av1_nvenc`

These apply to all NVENC encoders:

Valid presets: `p7` through `p1`, where p7 is the slowest and p1 is the fastest\
Default preset (if no preset is specified): `p7`\
Extra FFmpeg parameters: `-multipass fullres`

## AMF (AMD)
AMF is the hardware encoder some AMD GPUs have. [Depending on your GPU](https://www.amd.com/en/products/graphics/radeon-for-creators/video-editing.html#formats), FF2ppress supports the following encoders:
- `h264_amf`
- `hevc_amf`
- `av1_amf`

These apply to all AMF encoders:

Valid presets: `speed`, `balanced`, `quality`, `high_quality`\
Default preset (if no preset is specified): `high_quality`

# Audio Encoders
Available audio encoders are:
- `libopus`
- `aac`

The default target audio bitrate is `128` (kbps) or the input video's audio bitrate, if it's lower.