# Script Parameters
Here you can find a list of the parameters you can pass to ff2ppress, explanations on what each of them does, and usage examples.
Some parameters have name aliases. You can either use them by their full name or by the alias. For example, you can use either `-inputvideo` _or_ `-i`.

Most of these parameters have default values, which will be mentioned here if applicable.

To enable/disable boolean parameters, you can pass `1` or `0`, respectively. For example: `-FancyRename 0` or `-retry 1`

## Basic Parameters
### -InputVideo (Alias: -i)
The path to the video file you want to compress. Out of the box, this is the only required argument for the script to function.

**Usage:**\
`-i "C:\Users\Mot\Videos\video.mp4"`\
`-InputVideo video.mp4` (relative paths work as well)

### -TargetVideoSize_MiB (Alias: -s)
**Default**: `20`

Target size of the output video file in MiB (mebibytes).

**Usage:**\
`-s 10`\
`-s 50`\
`-s 6.7` (decimals work as well)\
`-s 12.34`

### -OutputFolder (Alias: -o)
**Default:** Same folder as the input video

Path of an output folder. The folder must exist first, the script won't create it.

**Usage:**\
`-o  C:\Users\Mot\Desktop`\
`-o  .\Desktop\CreativeFolderName` (relative paths work as well)

### -TargetVideoFileExtension (Alias: -ext)
**Default:** `mp4` (regardless of the input video's extension)

The file extension of the output video file.

**Example:**\
If you hate `mp4`, you can change the output file extension to `mkv` for example: `-ext mkv`. Keep in mind that different codecs may not accept all video containers (extensions). For example [AV1](Encoders.md#libsvtav1) doesnt work in `mov` files.

While this script was not intended to create animated images such as gif files, you can still use an animated `avif` file if you use the `libsvtav1` video encoder. Remember to also make the script [discard the audio](Parameters.md#-targetaudiobitrate_kbps-alias--bra) by using `-bra 0`. Since animated `avif` images still use the AV1 codec, which may be slow to decode for some devices, its best to lower the [resolution](#-targetvideoheight-alias--h---targetvideowidth-alias--w), [frame-rate](#passing-other-ffmpeg-arguments), video preset, and even enable some svtav1 [parameters](#-encoderparameters-alias--params) which should ease playback:\
`ff2ppress -i input.mp4 -ext avif -bra 0 -cv libsvtav1 -cvpreset 8 -h 504 -vf fps=30 -params fast-decode=2:tile-columns=1`

**Usage:**\
`-ext mkv`\
`-ext avif` (for animated avif consider the other parameters you need to set which are mentioned above)

### -FancyRename (bool)
**Default:** `1`

This controls whether or not output file names contain the target size, video encoder, and encoder preset in their names.

**Example:**\
With fancyrename enabled, output file names may look like this: `compressed_<TargetVideoSize>mib_<OriginalFileName>_<VideoEncoder>_<VideoEncoderPreset>.mp4`\
For example: `compressed_5mib_BLUE PRINCE_libx265_medium.mp4`

Disabling fancyrename makes ff2ppress only add `compressed_` at the start of the original file name, with no extra target size/encoder information.\
For example: `compressed_BLUE PRINCE.mp4`

**Usage:**\
`-fancyrename 0` (disable)\
`-fancyrename 1` (enable)

## Video Parameters
### -VideoEncoder (Alias: -cv)
**Default:** `libx265`

The video encoder used for compressing the input video. Not all FFmpeg encoders are available to use through ff2ppress. Check the available [encoders](Encoders.md).

**Usage:**\
`-cv libx264`\
`-cv hevc_nvenc`\
`-cv libsvtav1`

### -VideoEncoderPreset (Alias: -cvpreset)
**Default:** Depends on the selected encoder. See [Encoders.md](Encoders.md)

The video preset for the selected encoder. Each encoder may have different preset naming schemes, so check the supported presets for each [encoder](Encoders.md).

**Example:**\
Each encoder has their own "presets" which is the main decider between the encoding speed and quality. Presets are not comparable between encoders, for example `libx265`'s `medium` preset will not achieve the same quality or speed as `libx264`'s `medium` preset.

If you want to change the default presets for each codec inside the script, search for the `$EncoderPresetInfo` hash table and edit the `Default` values.

**Usage:**\
`-cvpreset veryfast` (this is a valid preset for `libx265` and `libx264`)\
`-cvpreset p5` (this is a valid preset for `hevc_nvenc`, `h264_nvenc`, `av1_nvenc`)\
`-cvpreset 7` (valid for `libsvtav1` for example)

### -EncoderParameters (Alias: -params)
Colon-separated list of encoder-specific parameters. This uses FFmpeg's `-<encoder>-params` argument, but ff2ppress automatically uses the correct name for the selected encoder.

**Example:**\
Let's say you selected the `libsvtav1` encoder, and you wish to change its advanced [parameters](https://gitlab.com/AOMediaCodec/SVT-AV1/-/blob/master/Docs/Parameters.md), such as [Variance Boost](https://gitlab.com/AOMediaCodec/SVT-AV1/-/blob/master/Docs/Appendix-Variance-Boost.md) (variance boost is enabled by default by the script).\
You can use `-params` like so:\
`-params variance-boost-strength=3:variance-octile=4`\
This will correctly pass `-svtav1-params variance-boost-strength=3:variance-octile=4` to FFmpeg.

If encoders add their own "Extra FFmpeg parameters" which use the `-<encoder>-params` option FF2ppress will merge any -params you pass. For example, when using [libx265](Encoders.md#libx265) the script automatically adds `-libx265-params no-slow-firstpass=1`, but you can still use `-params example-parameter=1` and your options will get merged with the script's options, resulting into: `-libx265-params no-slow-firstpass=1:example-parameter=1`. Since ffmpegs seems to deal with duplicate parameters by using the last added one, you can overwrite these parameters by simply adding them again with your desired value: `-params no-slow-firstpass=0` _which results into:_ `-libx265-params no-slow-firstpass=1:no-slow-firstpass=0`, which will disable [no-slow-firstpass](https://x265.readthedocs.io/en/master/cli.html#cmdoption-slow-firstpass)

**Usage:**\
`-params lp=4:enable-variance-boost=1` (these are parameters for `libsvtav1` as an example)

### -TargetVideoHeight (Alias: -h) & -TargetVideoWidth (Alias: -w)
**Default:** `-1` (does not rescale the video)

Set a video height or width in pixels to rescale the video. Since this uses ffmpeg's [scale](https://ffmpeg.org/ffmpeg-filters.html#scale-1) video filter, values can also be negative numbers such as any `-n` (keeps the aspect ratio and makes the calculated side divisible by `n`)

**Example:**\
You can use either `-h` or `-w`, and the unset value will scale correctly to keep the aspect ratio of the video.
Make sure the selected value won't result in a fractional resolution on the other side. If you’d like, you can use a [calculator](https://calculateaspectratio.com/).

Scaling down a video can make encoding faster, of course at the cost of overall video quality. You'd generally only set the height `-h` to rescale videos. For example, if you have a 2560x1440 video, using `-h 1080` will scale the video down to 1920x1080.

**Usage:**\
`-h 1080`\
`-h 720`\
`-w 1920`\
`-h 1080 -w 1920` (you can set both values, but its unnecessary)\
`-h 736 -w 201` (nothing is stopping you from picking incorrect resolutions for the aspect ratio, but it will result in a funky looking video)

### -TargetVideoTrim (Alias: -trim)
Set a start and end timestamp separated by "-" like so: `-trim <start_timestamp>-<end_timestamp>`, to keep that section of the video while the rest will be trimmed out. Equivalent to using ffmpeg's `-ss <start>` and `-to <end>`.
Timestamps can have the following formats: 
- Seconds 
- MM:SS
- HH:MM:SS
- HH:MM:SS.mmm

The end timestamp can be set to `end` to set it to the duration of the input video; in other words, the end of the video.

The video bitrate will be calculated correctly to account for the changed video duration. In some cases, the target bitrate will end up being higher than the input video bitrate. See: [ForceVideoEncoding](Parameters.md#-forcevideoencoding-bool) parameter.

**Usage:**\
`-trim 0-10` (keep the first 10 seconds of the video, cut out the rest)\
`-trim 5-1:0` (keep the video from the 5th second to the 1st minute, cut out the rest) (you can combine timestamps with no issue)\
`-trim 10-end` (cut the first 10 seconds of the video)\
`-trim 0:1:30.5-end` (cut out the first 1 minute, 30 seconds and 0.5 seconds)

### -ForceVideoEncoding (bool)
**Default:** `1`

When using [-trim](Parameters.md#-targetvideotrim-alias--trim), there could be a chance that the target video bitrate will end up being higher than the starting video target. This (_very_ roughly) means that trimming the video will be enough to get it under the target file size without having to re-encode the video.

Enabling `ForceVideoEncoding` will always re-encode the video, even if the target video bitrate is higher than the input. Encoding may be slow, but will result in a video with no issues.

Disabling `ForceVideoEncoding` will attempt to copy the video and audio codec while just trimming the video. This approach may make it so the start of the output video will be black for a few seconds.

Just trimming the video may not always result in a met target size, but if you have [RetryEncodingIfTargetNotMet](Parameters.md#-retryencodingiftargetnotmet-alias--retry-bool) enabled, the script will fall back to normal re-encoding to try to get the video below the target size.

**Usage:**\
`-forcevideoencoding 0` (disable)

### -TargetVideoBitrate_kbps (Alias: -brv)
Manually set a target video bitrate in kbps instead of letting ff2ppress calculate a video bitrate. Setting this makes the script ignore the [target size](Parameters.md#-targetvideosize_mib-alias--s) and will instead compress the input video with your desired bitrate.

**Usage:**\
`-brv 1000` (this will forcefully set the video bitrate to 1000 kbps)

### -BitratePercentageLow (Alias: -brlow)
**Default:** `0`

A percentage of how much the final target video bitrate should be lowered. This can be used without explicitly setting a [target size](Parameters.md#-targetvideosize_mib-alias--s) to instead lower the input video's bitrate by the percentage.

**Example:**\
Sometimes the output video size overshoots the target size, and the script will have to [retry](Parameters.md#-retryencodingiftargetnotmet-alias--retry-bool) with a lower video bitrate. If you want to make sure the video will get below the target size in one attempt you may, for example, use `-brlow 3` to lower the target bitrate by 3% before running FFmpeg.

If you dont have a specific target size requirement for a video, you may use `-brlow` **without** setting [-s](Parameters.md#-targetvideosize_mib-alias--s) to lower the input video's size by a rough percentage\*. For example `-brlow 50` will lower the input video's bitrate by 50% and use that as the target bitrate.\
\*Of course `-brlow` only affects the video bitrate, so the [audio bitrate](Parameters.md#-targetaudiobitrate_kbps-alias--bra) won't be accounted for.

**Usage:**\
`-s 20 -brlow 3` (target size MUST be set in order to allow the script to calculate a video bitrate for the target size, and brlow to lower it by 3%)\
`-brlow 3` (NOT setting a target size will only lower the input video's bitrate by 3%)\
`-brlow 60` (since a target size was not set, lower the input video's bitrate by 60%)

## Audio Parameters
### -SelectedAudioEncoder (Alias: -ca)
**Default:** `libopus`

The audio encoder used for compressing the input video's audio. Not all FFmpeg encoders are available to use through ff2ppress. Check the available [encoders](Encoders.md#audio-encoders).

Keep in mind that if [ForceAudioEncoding](Parameters.md#-forceaudioencoding-bool) is disabled, and if the input video's audio bitrate is below the [target audio bitrate](Parameters.md#-targetaudiobitrate_kbps-alias--bra), the script will skip re-encoding the audio, and it will just copy the audio stream from the input video to the output video.

**Usage:**\
`-ca aac`\
`-ca libopus`

### -TargetAudioBitrate_kbps (Alias: -bra)
**Default:** `128`

The target audio bitrate in kbps. Can be set to 0 to completely discard the audio.

If the input video's audio bitrate is lower than the target audio bitrate, ff2ppress will use the lower audio bitrate. In this case, if [ForceAudioEncoding](Parameters.md#-forceaudioencoding-bool) is disabled, the script will skip re-encoding the audio and it will just copy the audio stream from the input video to the output video.

**Usage:**\
`-bra 96`\
`-bra 192`

### -ForceAudioEncoding (bool)
**Default:** `0`

Enables re-encoding the audio with the [selected encoder](Parameters.md#-selectedaudioencoder-alias--ca), even if the input video's audio bitrate is lower than the target audio bitrate.

**Usage:**\
`-ForceAudioEncoding 1` (will always re-encode the audio)

### -PrioritizeAudioBitrate (bool)
**Default:** `0`

Controls whether or not to automatically lower the audio bitrate so the audio takes up 20% or less of the output video file.

**Example:**\
After the video bitrate has been calculated, the script checks if the audio would take up more than 20% of the output video file. If it would, the script automatically recalculates the audio bitrate so it takes at most 20% of the file. This prevents the audio bitrate from leaving proportionally less bitrate for the video stream, or worse, the audio bitrate taking up more than 100% of the file. This specific issue tends to happen with long videos set to very small target sizes.

Use PrioritizeAudioBitrate to prevent the script automatically lowering the bitrate so it takes up 20% of the file. The script will still check if the audio would take 100% or more of the file target size.

**Usage:**\
`-PrioritizeAudioBitrate 1` (if the edge case mentioned above gets triggered, audio will not be recalculated to fit 20% of the file)

## Other Parameters
### -InputAudioStream (Alias: -audiostream)
**Default:** `0` (the first available audio stream).

Choose the audio stream of a multi-stream video file.

**Example:**\
If the input video has multiple audio streams, ff2ppress can only keep one of them. Stream indexes start at 0, so if you want to keep the 2nd audio stream, you can use `-audiostream 1`.

**Usage:**\
`-audiostream 1`\
`-audiostream 3`

### -InputVideoStream (Alias: -videostream)
**Default:** `0` (the first available video stream).

Choose the video stream of a multi-stream video file.

**Example:**\
If the input video has multiple video streams ff2ppress can only keep one of them. Stream indexes start at 0, so if you want to keep the 2nd video stream, you can use `-videostream 1`.

**Usage:**\
`-videostream 6`\
`-videostream 7`(WHY would you have a file with this many video streams??)

### -RetryEncodingIfTargetNotMet (Alias: -retry) (bool)
**Default:** `1`

Automatically retry to encode the video if it fails to get down to the target size.\
The [-retrylow](Parameters.md#-retryencodingpercentagelowamount-alias--retrylow) parameter determines by how much the bitrate should be lowered on each attempt.

**Usage:**\
`-retry 0` (disable automatic retry if the video goes over the target size)

### -RetryEncodingPercentageLowAmount (Alias: -retrylow)
**Default:** `-1` (dynamic mode enabled)

When [retrying](Parameters.md#-retryencodingiftargetnotmet-alias--retry-bool) to re-encode the video, lower the target video bitrate by this percentage amount.\
If this value is set to a negative number (e.g -1), the percentage will be selected dynamically based on how much the resulting video overshot the target size.

**Usage:**\
`-retrylow 5` (each subsequent retry lowers the bitrate by 5%)\
`-retrylow -1` (enable dynamic mode)

### -ReusePassLog (bool)
**Default:** `1`

When [retrying](#-retryencodingiftargetnotmet-alias--retry-bool), reuse the pass log file from the 1st initial pass.

**Example:**\
If ReusePassLog is disabled, every time the script retries to encode the video with a lower bitrate, it always runs both the 1st and 2nd pass. Depending on the encoder this can be a lengthy process, but it is unecessary.

ReusePassLog will keep the log file of first pass of the first attempt, and subsequent retries will use that log file instead of re-running the 1st pass, esentially skipping the 1st pass. This greatly reduces the encoding time for retries.

**Usage:**\
`-reusepasslog 0` (always do the 1st pass when retrying)

### -UseProgressBar (Alias: -fancybar) (bool)
**Default:** `1`

Whether or not to display FF2ppress's own progress bar while encoding the video. Disabling this displays ffmpeg's native progress information instead.

**Usage:**\
`-fancybar 0` (disable the script's loading bar, use FFmpeg's "-stats" instead)

### -OverwriteFiles (Alias: -y)
**Default:** `1`

In case the output video file already exists, this controls whether or not to overwrite it. Possible values are:
- `0` (never overwrite files, will exit the script)
- `1` (always overwrite existing files)
- `2` (always prompt the user and let them choose)

**Usage:**\
`-y 0` (wont overwrite existing files)\
`-y 2` (if the file exists, ask the user if it should be overwritten)

### -SkipInputFileSizeCheck (Alias: -nosizecheck) (bool)
**Default:** `0`

Whether or not to check if the input file size is already below the target size.

**Example:**\
By default, ff2ppress will immediately exit if the input video file size is already below the target file size. This check only happens if a target size is specified via [-s](Parameters.md#-targetvideosize_mib-alias--s) (or when it's used by default). The check isn't relevant when the user manually specified a video bitrate via [-brv](Parameters.md#-targetvideobitrate_kbps-alias--brv), or a bitrate lowering percentage via [-brlow](Parameters.md#-bitratepercentagelow-alias--brlow) without setting -s.

Enabling -nosizecheck will skip this check, and the script will target the selected file size regardless of the input video's size. This means that even if you input a 5mb file with the target size of 20mb, the script will still target the file size, which will result in a larger output file than the input.

**Usage:**\
`-nosizecheck 1` (skip the input file size check)

## Debug Mode (see the ffmpeg argument list before compressing)

You can use PowerShell's `-debug` flag when running ff2ppress to see the full ffmpeg argument lists before running ffmpeg, as well as any other debug messages. The script will automatically pause so you can read the argument list.

**Example:**
```
ff2ppress.ps1 -i video.mp4 -debug
```

## Passing Other FFmpeg Arguments

FF2ppress allows the use of most FFmpeg arguments/flags by simply adding them to the script just like you would to FFmpeg. ANY additional parameters which are passed to this script that PowerShell does not recognize will be instead redirected to FFmpeg itself.

This feature is useful if you wish to achieve something that this script's own parameters does not handle, and you know theres a native FFmpeg parameter can do it.

**Examples:**

Add `-metadata` to the output video: 
```
ff2ppress.ps1 -i video.mp4 -cv libx264 -s 50 -metadata comment="yay metadata" -metadata title="the sickest title"
```

Use various video or audio [filters](https://ffmpeg.org/ffmpeg-filters.htm), such as `fps` to change the output framerate of the video:
```
ff2ppress.ps1 -i video.mp4 -vf fps=30
```

Some [hardware encoders](Encoders.md#hardware-video-encoders) don't support 10-bit videos, so in order to compress those you may need to change the pixel format to force 8-bit color:
```
ff2ppress.ps1 -i video.mp4 -cv h264_nvenc -pix_fmt yuv420p
```

The script may automatically add extra FFmpeg arguments when certain [encoders](Encoders.md) are selected. Since FFmpeg seems to deal with duplicate arguments by picking the last specified argument, one could overwrite ff2ppress's extra arguments by adding them again. For example, to disable `-multipass` mode (which is automatically enabled) for nvenc encoders:
```
ff2ppress.ps1 -i video.mp4 -cv hevc_nvenc -multipass disabled
```

### Caveats and Limitations:

- If you need to chain several options with a comma, for example when you're specifying multiple video filters with `-vf` (or `-filter:v`), you may need to put the entire comma-separated options in quotes like so:

```
ff2ppress.ps1 -i video.mp4 -filter:v "zscale=t=linear:npl=100,format=gbrpf32le,zscale=p=bt709,tonemap=tonemap=hable:desat=0,zscale=t=bt709:m=bt709:r=tv,format=yuv420p"
```
- Your arguments will be placed right BEFORE the output file argument inside the ffmpeg argument lists. You can use [-debug](#debug-mode-see-the-ffmpeg-argument-list-before-compressing) to see exactly how the ffmpeg argument lists will look before compressing.

- Your arguments WILL be used for both passes.

- Your arguments will NOT be used for the "[just trimming](Parameters.md#-forcevideoencoding-bool)" argument list.

- FF2ppress's own [-h & -w](Parameters.md#-targetvideoheight-alias--h---targetvideowidth-alias--w) parameters use ffmpeg's video filter parameter under the hood. You can add your own video filters just fine, and the script will merge these filters for you, though the rescale args will be placed first in the filter list (for example: `-vf scale=-1:720,your=filter,example=filter`).

- You cannot pass an ffmpeg argument that starts with the same letter(s) as any script parameter mentioned in this document. PowerShell will try to match that parameter to a script parameter, but will fail.\
I haven't found a lot of common parameters can't be passed because of this quirk, but for example, trying to use ffmpeg's `-f` parameter will gets you the error: `... parameter name 'f' is ambiguous. Possible matches include: -fancyrename -ForceVideoEncoding -ForceAudioEncoding.`