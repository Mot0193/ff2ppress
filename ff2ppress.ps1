param(
    [Alias("i")]
    $InputVideo,
    [Alias("s")]
    [float]$TargetVideoSize_MiB = 20,

    [Alias("o")]
    $OutputFolder,
    $FancyRename = $true,
    [Alias("ext")]
    $TargetVideoFileExtension = "mp4",

    [Alias("cv")]
    $VideoEncoder = "libx265",
    [Alias("cvpreset")]
    $VideoEncoderPreset,
    [Alias("params")]
    $EncoderParameters,

    [Alias("h")]
    $TargetVideoHeight = -1,
    [Alias("w")]
    $TargetVideoWidth = -1,
    [Alias("trim")]
    $TargetVideoTrim,
    $ForceVideoEncoding = 1,
    [Alias("brv")]
    [float]$TargetVideoBitrate_kbps,
    [Alias("brlow")]
    $BitratePercentageLow = 0,

    [Alias("audiostream")]
    $InputAudioStream = 0,
    [Alias("videostream")]
    $InputVideoStream = 0,

    [Alias("ca")]
    $SelectedAudioEncoder = "libopus",
    [Alias("bra")]
    [float]$TargetAudioBitrate_kbps = "128",
    $ForceAudioEncoding = $false,
    $PrioritizeAudioBitrate = $false,

    [Alias("retry")]
    $RetryEncodingIfTargetNotMet = $true,
    [Alias("retrylow")]
    $RetryEncodingPercentageLowAmount = -1, # negative values enables dynamic mode
    [Alias("nosizecheck")]
    $SkipInputFileSizeCheck = $false,
    $ReusePassLog = $true,

    [Alias("fancybar")]
    $UseProgressBar = $true,

    [Alias("y")]
    [int]$OverwriteFiles = 1, # If file exists, 0 = dont overwrite and exit; 1 = overwrite; 2 = ask

    [Parameter(ValueFromRemainingArguments)]
    [string[]]$RemainingFFmpegUserArguments
)
$InformationPreference = "Continue" # The defaults for printing Information and Debug messages are "SilentlyContinue". You can comment/uncomment these lines to enable/disable printing these messages. Or if one of them is uncommented you can use the respective -Debug or -InformationAction parameters to change their defaults
#$DebugPreference = "Continue"

. "$PSScriptRoot/ff2p-functions/ff2p-probing.ps1"
. "$PSScriptRoot/ff2p-functions/ff2p-argprocessing"
. "$PSScriptRoot/ff2p-functions/ff2p-invokeffmpeg"

$FFmpegArg_JustTrimming = [System.Collections.Generic.List[string]]::new()
$FFmpegArg_Pass1 = [System.Collections.Generic.List[string]]::new()
$FFmpegArg_Pass2 = [System.Collections.Generic.List[string]]::new()

$PassLogDir = Join-Path ([System.IO.Path]::GetTempPath()) "ff2ppress-$PID"
New-Item -ItemType Directory -Force -Path $PassLogDir | Out-Null
$PassLogPrefix = Join-Path $PassLogDir "pass"
$NullDevice = if ($IsWindows) { "NUL" } else { "/dev/null" }

$IsFfmpegAvailable = [bool] (Get-Command -ErrorAction Ignore -Type Application ffmpeg)
if (-not $IsFfmpegAvailable){
    Write-Error "Ffmpeg is not installed or its not added to PATH."
    exit 1
}

try {
    $StartingVideoSize_MiB = (Get-Item -LiteralPath $InputVideo -ErrorAction Stop).Length / 1MB
}
catch {
    Write-Error "An input video file was not specified or does not exist."
    exit 1
}
$InputVideo = Resolve-Path -LiteralPath $InputVideo

if (-not $SkipInputFileSizeCheck -and ($StartingVideoSize_MiB -le $TargetVideoSize_MiB -and -not $PSBoundParameters.ContainsKey('TargetVideoBitrate_kbps') -and -not (-not $PSBoundParameters.ContainsKey('TargetVideoSize_MiB') -and $PSBoundParameters.ContainsKey('BitratePercentageLow')))) {
    # check if the input video size is under the target size, but only exit if the target bitrate wasnt manually set, and if brlow was used without setting a target size
    Write-Error "Target size can't be higher than the video's current size ($StartingVideoSize_MiB)."
    exit 1
}

# Probe duration
$StartingVideoDuration_sec = Get-VideoDuration $InputVideo $InputVideoStream $NullDevice
if (-not $StartingVideoDuration_sec){
    Write-Warning "Could not get the duration of the input video."
}

# Calculate the duration of the video if trim was used
if ($PSBoundParameters.ContainsKey("TargetVideoTrim")) {
    $TargetVideoTrimStart, $TargetVideoTrimEnd = $TargetVideoTrim.Split("-")
    try {
        [double]$TargetVideoDuration_sec = (ConvertTo-Seconds $TargetVideoTrimEnd) - (ConvertTo-Seconds $TargetVideoTrimStart)
    }
    catch {
        Write-Error "Could not calculate the trimmed video duration."
        Write-Error $_ # writes the exception thrown from ConvertTo-Seconds
        exit 1
    }
}
else {
    if (-not $StartingVideoDuration_sec){
        Write-Error "Could not determine the duration of the output video. Try to -trim the video so the output duration will be known."
        exit 1
    }
    else { $TargetVideoDuration_sec = $StartingVideoDuration_sec }
}

# Probe audio bitrate
$TargetAudioEncoder = $SelectedAudioEncoder
$AudioStreamsExist = [bool](ffprobe -v error -select_streams a -show_entries stream=index -of csv $InputVideo)
#$AudioStreamsExist = $false # for testing purposes
if ($AudioStreamsExist){
    $StartingAudioBitrate_kbps = Get-AudioBitrate $InputVideo $InputAudioStream $StartingVideoDuration_sec $NullDevice
    
    if (-not $StartingAudioBitrate_kbps){
        Write-Warning "Could not get the audio bitrate of the input video."
    }
    elseif (-not($TargetAudioBitrate_kbps -eq 0) -and ($StartingAudioBitrate_kbps -le $TargetAudioBitrate_kbps)){
        if (-not $ForceAudioEncoding) {
            Write-Warning "The input audio bitrate is already below the target ($StartingAudioBitrate_kbps`kbps < $TargetAudioBitrate_kbps`kbps). Copying audio, wont transcode."
            $TargetAudioEncoder = "copy"
        }
        else {
            Write-Warning "Audio bitrate of the input video is lower than the target bitrate. Using $StartingAudioBitrate_kbps`kbps instead of $TargetAudioBitrate_kbps`kbps"
        }
        [float]$TargetAudioBitrate_kbps = $StartingAudioBitrate_kbps
    }
} 
else { $TargetAudioBitrate_kbps = 0 }

# Probe video bitrate
$StartingVideoBitrate_kbps = Get-VideoBitrate $InputVideo $InputVideoStream $StartingVideoDuration_sec $NullDevice
if (-not $StartingVideoBitrate_kbps){
    Write-Warning "Could not get the video bitrate of the input video."
}

if (-not($TargetVideoBitrate_kbps)){
    if (-not $PSBoundParameters.ContainsKey('TargetVideoSize_MiB') -and $PSBoundParameters.ContainsKey('BitratePercentageLow')){
        if ($StartingVideoBitrate_kbps){
            Write-Host "Target size was not given, using BitratePercentageLow on the input video's bitrate instead"
            $TargetVideoBitrate_kbps = $StartingVideoBitrate_kbps * (1 - ($BitratePercentageLow / 100))
        } 
        else {
            Write-Error "Cannot use BitratePercentageLow if the starting video bitrate is unknown."
            exit 1
        }
    }
    else {
        [float]$TargetVideoSize_kbit = $TargetVideoSize_MiB * 8388.608
        [float]$TargetAudioSize_kbit = $TargetAudioBitrate_kbps * $TargetVideoDuration_sec # the approximate size of the whole audio
        $TargetVideoBitrate_kbps = ($TargetVideoSize_kbit - $TargetAudioSize_kbit) / $TargetVideoDuration_sec # the bitrate for the video would be the targeted size - approximate audio size, all divided by the duration 

        if (($TargetAudioSize_kbit / $TargetVideoSize_kbit) -gt 0.2) {
            if (-not $PrioritizeAudioBitrate) {
                Write-Warning "Audio size would be over 20% of the target size. Re-calculating audio bitrate so audio will take up 20% of the file..."
                # In normal use cases this will hopefully never happen, but with very long videos that are set to very low target sizes this can become an issue.
                $TargetAudioEncoder = $SelectedAudioEncoder # dont forget to also re-select the audio encoder. This gets set once earlier in the code, but just in case the input video audio is both below the target (which will set the encoder to "copy") AND the audio will trigger this 20% check, we need to set the encoder to the selected one once again
                $TargetAudioBitrate_kbps = 0.2 * $TargetVideoSize_kbit / $TargetVideoDuration_sec
                $TargetAudioSize_kbit = $TargetAudioBitrate_kbps * $TargetVideoDuration_sec
            }
            else {
                Write-Warning "Audio will be over 20% of the target size because you enabled PrioritizeAudioBitrate."
                if (($TargetAudioSize_kbit / $TargetVideoSize_kbit) -ge 1) {
                    Write-Error "Audio would take up more than the entire video target. Either disable PrioritizeAudioBitrate or lower the audio bitrate!"
                    exit 1
                }
            }
            $TargetVideoBitrate_kbps = ($TargetVideoSize_kbit - $TargetAudioSize_kbit) / $TargetVideoDuration_sec # recalculate the video bitrate to accommodate the new audio bitrate
        }

        if ($BitratePercentageLow -gt 0) {
            $TargetVideoBitrate_kbps = $TargetVideoBitrate_kbps * (1 - ($BitratePercentageLow / 100))
        }
    }
}

if ($TargetVideoBitrate_kbps -le 0) {
    Write-Error "Target bitrate is not set or its not higher than 0."
    exit 1
}

$EncoderPresetInfo = @{
    "libx265"    = @{ Valid = "ultrafast","superfast","veryfast","faster","fast","medium","slow","slower","veryslow","placebo"; Default = "medium"; EncParamsCompatible = $true; DefaultExtraArgs = @("-x265-params", "no-slow-firstpass=1") }
    "libx264"    = @{ Valid = "ultrafast","superfast","veryfast","faster","fast","medium","slow","slower","veryslow","placebo"; Default = "slower"; EncParamsCompatible = $true }
    "libsvtav1"  = @{ Valid = 0 .. 11; Default = "5"; EncParamsCompatible = $true; DefaultExtraArgs = @("-svtav1-params", "tf-strength=0:enable-variance-boost=1"); MaxTilesColRow = 4,6 }

    "hevc_nvenc" = @{ Valid = "p1","p2","p3","p4","p5","p6","p7"; Default = "p7"; Skip1Pass = $true; DefaultExtraArgs = @("-multipass", "fullres") }
    "h264_nvenc" = @{ Valid = "p1","p2","p3","p4","p5","p6","p7"; Default = "p7"; Skip1Pass = $true; DefaultExtraArgs = @("-multipass", "fullres") }
    "av1_nvenc"  = @{ Valid = "p1","p2","p3","p4","p5","p6","p7"; Default = "p7"; Skip1Pass = $true; DefaultExtraArgs = @("-multipass", "fullres") }

    "hevc_amf" = @{ Valid = "speed","balanced","quality","high_quality"; Default = "high_quality" }
    "h264_amf" = @{ Valid = "speed","balanced","quality","high_quality"; Default = "high_quality" }
    "av1_amf" = @{ Valid = "speed","balanced","quality","high_quality"; Default = "high_quality" }

    "libaom-av1" = @{ Valid = 0 .. 8; Default = "6"; UsesCpuUsed = $true; EncParamsCompatible = $true; MaxTilesColRow = 6,6 }
    "libvpx-vp9" = @{ Valid = -8 .. 8; Default = "4"; UsesCpuUsed = $true }
}
$EncoderInfo = $EncoderPresetInfo[$VideoEncoder]

$AudioEncoders = @(
    "libopus",
    "aac",
    "copy"
)

if ($EncoderPresetInfo.ContainsKey($VideoEncoder)) {
    if ($VideoEncoderPreset -notin $EncoderInfo.Valid) {
        if ($PSBoundParameters.ContainsKey('VideoEncoderPreset')) {
            Write-Warning "Preset `"$VideoEncoderPreset`" is not a valid preset for $VideoEncoder, defaulting to preset `"$($EncoderInfo.Default)`"."
        }
        $VideoEncoderPreset = $EncoderInfo.Default
    }
}
else {
    Write-Error "Unknown/Unavailable video encoder: $VideoEncoder. Check the available encoders in readme."
    exit 1
}

Write-Information "[FF2PPRESS Video Info]"
Write-Information ("Starting Video Duration / Size / Bitrate : {0:F2} sec / {1:F2} MiB / {2:F2} kbps" -f $StartingVideoDuration_sec, $StartingVideoSize_MiB, $StartingVideoBitrate_kbps)
Write-Information ("Starting Audio Bitrate                   : {0:F2} kbps" -f $StartingAudioBitrate_kbps)

$EncodingAttempts = 0
[int]$EncodedFramesNumber = 0 # when fancybar is enabled, take note of the total encoded frames during the first pass via ffmpeg's -progress information, to then pass it to the 2nd pass. This needs to be outside the loop to avoid this getting reset if retries to encode, but the 1st pass gets skipped (when reusepasslog is enabled)
$EncodeTotal_Stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
# Start of encoding retry loop
while (1){
    if ($EncodingAttempts -gt 0) {Write-Information "[FF2PPRESS Video Info]"}
    Write-Information ("Target Video Duration / Size / Bitrate   : {0:F2} sec / {1:F2} MiB / {2:F2} kbps" -f $TargetVideoDuration_sec, $TargetVideoSize_MiB, $TargetVideoBitrate_kbps)
    Write-Information ("Target Audio Bitrate                     : {0:F2} kbps" -f $TargetAudioBitrate_kbps)
    Write-Information "[FF2PPRESS Video Info]"

    $FFmpegArg_JustTrimming.AddRange([string[]]@("-hide_banner", "-loglevel", "error", "-i", $InputVideo))
    $FFmpegArg_Pass1.AddRange([string[]]@("-hide_banner", "-loglevel", "error"))
    $FFmpegArg_Pass2.AddRange([string[]]@("-hide_banner", "-loglevel", "error"))

    if ($UseProgressBar){
        $FFmpegArg_Pass1.AddRange([string[]]@("-progress", "pipe:1", "-nostats"))
        $FFmpegArg_Pass2.AddRange([string[]]@("-progress", "pipe:1", "-nostats"))
    }
    else {
        $FFmpegArg_Pass1.Add("-stats")
        $FFmpegArg_Pass2.Add("-stats")
    }
    
    if ($PSBoundParameters.ContainsKey("TargetVideoTrim")) {
        $FFmpegArg_Pass1.AddRange( [string[]]@("-ss", $TargetVideoTrimStart ) )
        $FFmpegArg_Pass2.AddRange( [string[]]@("-ss", $TargetVideoTrimStart ) )

        if (-not($TargetVideoTrimEnd -eq "end")){
            $FFmpegArg_Pass1.AddRange( [string[]]@("-to", $TargetVideoTrimEnd) )
            $FFmpegArg_Pass2.AddRange( [string[]]@("-to", $TargetVideoTrimEnd) )
        }
    }

    $FFmpegArg_Pass1.AddRange([string[]]@("-i", $InputVideo))
    $FFmpegArg_Pass2.AddRange([string[]]@("-i", $InputVideo))
    
    if (($TargetVideoBitrate_kbps -ge $StartingVideoBitrate_kbps) -and ($EncodingAttempts -lt 1) -and $PSBoundParameters.ContainsKey('TargetVideoTrim')){
        # the target video bitrate being higher than the input video's bitrate isnt a very good decider for the just trimming mode. Ill need to account for the audio size too, but for now this works
        if ($ForceVideoEncoding -eq 0){
            Write-Warning("Target video bitrate is higher than the starting bitrate. Attempting to just trim the video, but this may result in a black video for the first few seconds. You may enable ForceVideoEncoding to re-encode the video even if the target bitrate is higher")
            $JustTrimmingEnabled = $true
            $FancyRename = $false
        }
        else {
            Write-Warning("Target video bitrate is higher than the starting bitrate. You may disable ForceVideoEncoding to try trimming the video without re-encoding.")
            $JustTrimmingEnabled = $false
        }
    }
    else { $JustTrimmingEnabled = $false }

    if ($FancyRename) {
        if (-not $PSBoundParameters.ContainsKey('TargetVideoBitrate_kbps') -and -not (-not $PSBoundParameters.ContainsKey('TargetVideoSize_MiB') -and $PSBoundParameters.ContainsKey('BitratePercentageLow'))) { 
            $outputfilename = "compressed_$($TargetVideoSize_MiB)mib_$([IO.Path]::GetFileNameWithoutExtension($InputVideo))_$($VideoEncoder)_$($VideoEncoderPreset).$TargetVideoFileExtension" 
        }
        else { $outputfilename = "compressed_$([IO.Path]::GetFileNameWithoutExtension($InputVideo))_$($VideoEncoder)_$($VideoEncoderPreset).$TargetVideoFileExtension" }
    }
    else {
        $outputfilename = "compressed_$([IO.Path]::GetFileNameWithoutExtension($InputVideo)).$TargetVideoFileExtension"
    }

    if (-not $OutputFolder) {
        $InputVideoFullPath = Resolve-Path -LiteralPath $InputVideo
        $FinalOutputFile = Join-Path $(Split-Path -LiteralPath $InputVideoFullPath) $outputfilename
    }
    elseif (Test-Path -LiteralPath $OutputFolder) {
        $FinalOutputFile = Join-Path $OutputFolder $outputfilename
    }
    else {
        Write-Error "Output folder is invalid or it does not exist: `"$OutputFolder`"." 
        exit 1
    }

    if (Test-Path -Path $FinalOutputFile){
        switch ($OverwriteFiles) {
            0 {
                Write-Error "File `'$FinalOutputFile`' already exists. Not overwriting."
                exit 1
            }
            1 {
                Write-Warning "Overwriting existing file on the 2nd pass."
                $FFmpegArg_JustTrimming.Add("-y")
                $FFmpegArg_Pass1.Add("-y")
                $FFmpegArg_Pass2.Add("-y")
            }
            2 {
                Write-Warning "File `'$FinalOutputFile`' already exists."
                $response = Read-Host "Overwrite? [n/Y]"
                if ($response -ne "n"){
                    $FFmpegArg_JustTrimming.Add("-y")
                    $FFmpegArg_Pass1.Add("-y")
                    $FFmpegArg_Pass2.Add("-y")
                }
                else {
                    Write-Host "Not overwriting file."
                    exit 0
                }
            }
        }
    }
    Write-Host "Output file path: `"$FinalOutputFile`"."

    if ($JustTrimmingEnabled){
        $FFmpegArg_JustTrimming.AddRange( [string[]]@("-map", "0:v:$InputVideoStream") )
        if ($TargetAudioBitrate_kbps -ne 0) { $FFmpegArg_JustTrimming.AddRange( [string[]]@("-map", "0:a:$InputAudioStream") ) }

        $FFmpegArg_JustTrimming.AddRange( [string[]]@("-ss", $TargetVideoTrimStart ) )
        if (-not($TargetVideoTrimEnd -eq "end")){
            $FFmpegArg_JustTrimming.AddRange( [string[]]@("-to", $TargetVideoTrimEnd) )
        }

        $FFmpegArg_JustTrimming.AddRange( [string[]]@("-c:v", "copy", "-c:a", "copy") )
        $FFmpegArg_JustTrimming.Add($FinalOutputFile)
    }
    else {
        $FFmpegArg_Pass1.AddRange( [string[]]@("-c:v", $VideoEncoder) )
        $FFmpegArg_Pass2.AddRange( [string[]]@("-c:v", $VideoEncoder) )

        $FFmpegArg_Pass1.AddRange( [string[]]@("-b:v", "$TargetVideoBitrate_kbps`k") )
        $FFmpegArg_Pass2.AddRange( [string[]]@("-b:v", "$TargetVideoBitrate_kbps`k") )

        if ($EncoderInfo.ContainsKey("UsesCpuUsed")) {
            # libvpx-vp9 and libaom-av1 uses the -cpu-used parameter instead of -preset
            $FFmpegArg_Pass1.AddRange( [string[]]@("-cpu-used", $VideoEncoderPreset ) )
            $FFmpegArg_Pass2.AddRange( [string[]]@("-cpu-used", $VideoEncoderPreset ) )
        }
        else {
            $FFmpegArg_Pass1.AddRange( [string[]]@("-preset", $VideoEncoderPreset) )
            $FFmpegArg_Pass2.AddRange( [string[]]@("-preset", $VideoEncoderPreset) )
        }
        
        if ($EncoderInfo.ContainsKey("DefaultExtraArgs")){
            # add extra arguments if they exist in the EncoderPresetInfo table. For example, for libaom-av1 and libvpx-vp9, enable -row-mt; For nvenc encoders enable CBR and multipass
            $FFmpegArg_Pass1.AddRange([string[]]$EncoderInfo.DefaultExtraArgs)
            $FFmpegArg_Pass2.AddRange([string[]]$EncoderInfo.DefaultExtraArgs)
        }

        if ($EncoderInfo.ContainsKey("MaxTilesColRow")) {
            # instead of trying to recreate ffmpeg's resolution calculation when using negative values for the scale filter (such as -1, -2, -n), just use the scale filter on a single frame. The framecrc format prints a "#dimensions 0:" value, which we can yoink
            # is doing this slower than just calculating the resolution myself? most likely. but im lazy
            $output = ffmpeg -v error -i $InputVideo -map "0:v:$InputVideoStream" -vf "scale=${TargetVideoWidth}:${TargetVideoHeight}" -frames:v 1 -f framecrc -

            if ($LASTEXITCODE -eq 0 -and "$output" -match '#dimensions 0: (\d+)x(\d+)') {

                [int]$TargetColumnLog2 = 0
                [int]$TargetRowLog2 = 0
                Get-AutoTiles ([int]$Matches[2]) ([int]$Matches[1]) ([ref]$TargetColumnLog2) ([ref]$TargetRowLog2)

                $TargetColumnLog2 = [math]::Min($TargetColumnLog2, $EncoderInfo.MaxTilesColRow[0])
                $TargetRowLog2 = [math]::Min($TargetRowLog2, $EncoderInfo.MaxTilesColRow[1])

                Write-Information "Using tile-columns $TargetColumnLog2 and tile-rows $TargetRowLog2 for $VideoEncoder (unless overwritten by user)."

                if ($VideoEncoder -eq "libsvtav1"){
                    $FFmpegArg_Pass1.AddRange( [string[]]@("-svtav1-params", "tile-columns=${TargetColumnLog2}:tile-rows=${TargetRowLog2}") )
                    $FFmpegArg_Pass2.AddRange( [string[]]@("-svtav1-params", "tile-columns=${TargetColumnLog2}:tile-rows=${TargetRowLog2}") )
                }
                else {
                    $FFmpegArg_Pass1.AddRange( [string[]]@("-tile-columns", $TargetColumnLog2, "-tile-rows", $TargetRowLog2) )
                    $FFmpegArg_Pass2.AddRange( [string[]]@("-tile-columns", $TargetColumnLog2, "-tile-rows", $TargetRowLog2) )
                }
            }
            else {
                Write-Warning "Could not determine the output resolution of the video. Automatic tiles won't be used."
            }
        }

        $FFmpegArg_Pass1.AddRange( [string[]]@("-map", "0:v:$InputVideoStream") )
        $FFmpegArg_Pass2.AddRange( [string[]]@("-map", "0:v:$InputVideoStream") )

        if ($AudioEncoders.Contains($TargetAudioEncoder)) {
            $FFmpegArg_Pass1.Add("-an") # discard audio on the 1st pass

            if (($TargetAudioBitrate_kbps -eq 0) -or -not $AudioStreamsExist){
                $FFmpegArg_Pass2.Add("-an")
                Write-Host "Target Audio Bitrate is 0. Audio stream will be discared."
            }
            else {
                $FFmpegArg_Pass2.AddRange( [string[]]@("-c:a", $TargetAudioEncoder, "-b:a", "$TargetAudioBitrate_kbps`k") )
                $FFmpegArg_Pass2.AddRange( [string[]]@("-map", "0:a:$InputAudioStream") )
            }
        }
        else {
            Write-Error "Unknown/Unavailable audio encoder. Check the available encoders in readme."
            exit 1
        }

        if (-not $EncoderInfo.ContainsKey("Skip1Pass")){
            $FFmpegArg_Pass1.AddRange( [string[]]@("-pass", "1", "-passlogfile", $PassLogPrefix) )
            $FFmpegArg_Pass2.AddRange( [string[]]@("-pass", "2", "-passlogfile", $PassLogPrefix) )
        }

        if ($EncoderParameters) {
            if ($EncoderInfo.ContainsKey("EncParamsCompatible")){
                if ($VideoEncoder -eq "libaom-av1") {
                    $codecparam = "aom" # the correct parameter name for this is -aom-params
                }
                else {
                    $codecparam = $VideoEncoder.Substring(3) # other encoders just start with "lib", so im just cutting the first 3 letters
                }

                $FFmpegArg_Pass1.AddRange( [string[]]@("-$codecparam-params", "$EncoderParameters") )
                $FFmpegArg_Pass2.AddRange( [string[]]@("-$codecparam-params", "$EncoderParameters") )

                # in case there are any defined DefaultExtraArgs encoder parameters in EncoderPresetInfo, merge user EncoderParameters too
                Merge-FfmpegDuplicateArgs $FFmpegArg_Pass1 @("-svtav1-params", "-aom-params", "-x264-params", "-x265-params") ":"
                Merge-FfmpegDuplicateArgs $FFmpegArg_Pass2 @("-svtav1-params", "-aom-params", "-x264-params", "-x265-params") ":"
            }
            else {
                Write-Warning "The video encoder $VideoEncoder does not support parameters via -params. Encoder parameters will be omitted."
            }
        }

        if (($TargetVideoWidth -ne -1) -or ($TargetVideoHeight -ne -1)) {
            $FFmpegArg_Pass1.AddRange( [string[]]@("-vf", "scale=$TargetVideoWidth`:$TargetVideoHeight") )
            $FFmpegArg_Pass2.AddRange( [string[]]@("-vf", "scale=$TargetVideoWidth`:$TargetVideoHeight") )
        }

        if ($RemainingFFmpegUserArguments.Count -gt 0){
            # powershell's parser splits arguments containing ":". For example when passing "-filter:v", it may results in 2 tokens: "-filter:", "v"
            # Repair-SplitColonTokens repairs split tokens like these
            [System.Collections.Generic.List[string]]$FFmpegArgs_Remaining =  Repair-SplitColonTokens $RemainingFFmpegUserArguments
            
            Write-Information "Found remaining ffmpeg arguments: $FFmpegArgs_Remaining"

            $FFmpegArg_Pass1.AddRange($FFmpegArgs_Remaining)
            $FFmpegArg_Pass2.AddRange($FFmpegArgs_Remaining)

            $FFmpegMergeableAliasMap = @{
                '-filter:v'   = '-vf'
                '-filter:a'   = '-af'
            }
            
            # Convert-MergeableAliases "normalizes" mergable arguments, so Merge-FfmpegDuplicateArgs wont have to worry about aliases (e.g "-filter:v" AND "-vf")
            Convert-MergeableAliases $FFmpegArg_Pass1 $FFmpegMergeableAliasMap
            Convert-MergeableAliases $FFmpegArg_Pass2 $FFmpegMergeableAliasMap
        }

        # Merge video/audio filters and encoder parameters. This merges any options which were added by the script (even if multiple instances were added), as well as any user-selected filters via $RemainingFFmpegUserArguments
        Merge-FfmpegDuplicateArgs $FFmpegArg_Pass1 @("-vf", "-af")
        Merge-FfmpegDuplicateArgs $FFmpegArg_Pass1 @("-svtav1-params", "-aom-params", "-x264-params", "-x265-params") ":"

        Merge-FfmpegDuplicateArgs $FFmpegArg_Pass2 @("-vf", "-af")
        Merge-FfmpegDuplicateArgs $FFmpegArg_Pass2 @("-svtav1-params", "-aom-params", "-x264-params", "-x265-params") ":"

        $FFmpegArg_Pass1.AddRange( [string[]]@("-f", "null", $NullDevice) )
        $FFmpegArg_Pass2.Add($FinalOutputFile)
    }

    if ($JustTrimmingEnabled) { Write-Debug "Final JustTrimming Arg List: $FFmpegArg_JustTrimming" }
    else {
        if (-not $EncoderInfo.ContainsKey("Skip1Pass")) { Write-Debug "Final Pass1 Arg List: $FFmpegArg_Pass1" }
        Write-Debug "Final Pass2 Arg List: $FFmpegArg_Pass2"
    }
    if ($DebugPreference -eq 'Continue'){
        # if debug is enabled, pause the script so you can see the debug messages before starting to encode
        $EncodeTotal_Stopwatch.Stop() # also pause the total encoding stopwatch
        Pause
        $EncodeTotal_Stopwatch.Start()
    }

    if ($EncodingAttempts -gt 0){
        $EncodeAttempt_Stopwatch.Restart()
    } else { $EncodeAttempt_Stopwatch = [System.Diagnostics.Stopwatch]::StartNew() }

    if ($JustTrimmingEnabled) {
        Write-Host "Just trimming the video..."
        ffmpeg $FFmpegArg_JustTrimming
    }
    else {
        $ProgressBarPass = 0
        
        if (-not $EncoderInfo.Skip1Pass){
            $ProgressBarPass++ # advance to pass 1. If the encoder is Skip1Pass, $ProgressBarPass remains 0, which is what we want for Write-ConsoleProgressBar or Invoke-FFmpeg
            
            if (-not(($EncodingAttempts -gt 0) -and $ReusePassLog)){
                
                $Pass1Stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
                $FFmpegExitCode = Invoke-FFmpeg -FFmpegArgList $FFmpegArg_Pass1 -VideoDuration $TargetVideoDuration_sec -PassNumber $ProgressBarPass -Pass1Stopwatch $Pass1Stopwatch -Frames ([ref]$EncodedFramesNumber) -UseProgressBar $UseProgressBar
                $Pass1Stopwatch.Stop()

            } 
            else { 
                Write-Host "Reusing previous pass log file"
                $Pass1Stopwatch = $null # null the pass1 stopwatch so the progress bar wont show the initial's pass time. This will make it show "N/A" instead
            }

            if ($FFmpegExitCode -ne 0) {
                Remove-Item -Recurse -Force -ErrorAction SilentlyContinue $PassLogDir
                exit $FFmpegExitCode
            }

            $ProgressBarPass++ # advance to pass 2
        }

        $Pass2Stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
        $FFmpegExitCode = Invoke-FFmpeg -FFmpegArgList $FFmpegArg_Pass2 -VideoDuration $TargetVideoDuration_sec -PassNumber $ProgressBarPass -Pass1Stopwatch $Pass1Stopwatch -Pass2Stopwatch $Pass2Stopwatch -Frames ([ref]$EncodedFramesNumber) -UseProgressBar $UseProgressBar
        $Pass2Stopwatch.Stop()

        if ($FFmpegExitCode -ne 0) {
            Remove-Item -Recurse -Force -ErrorAction SilentlyContinue $PassLogDir
            exit $FFmpegExitCode
        }

        if ($UseProgressBar) { Write-Host ""}
    }

    $EncodingAttempts++

    $ResultingVideoSize_MiB = (Get-Item -LiteralPath $FinalOutputFile -ErrorAction Stop).Length / 1MB

    if (($ResultingVideoSize_MiB -ge $TargetVideoSize_MiB) -and -not $PSBoundParameters.ContainsKey('TargetVideoBitrate_kbps') -and -not (-not $PSBoundParameters.ContainsKey('TargetVideoSize_MiB') -and $PSBoundParameters.ContainsKey('BitratePercentageLow'))) {
        if ($RetryEncodingIfTargetNotMet) {

            Write-Warning ("Resulting file size ({0:F2} MiB) is over the target size." -f $ResultingVideoSize_MiB)

            if ($JustTrimmingEnabled){
                Write-Warning ("Just trimming the video failed to get it down to size. Falling back to re-encoding...")
                $FancyRename = ($PSBoundParameters['FancyRename'] -eq $false) ? $PSBoundParameters['FancyRename'] : $true # if FancyRename was bound and set to false, keep it that way. if it wasnt bound or its true enable it since it was disabled automatically
            }
            else {
                if ($RetryEncodingPercentageLowAmount -lt 0){                    
                    # "dynamic" retry bitrate-lowering percentage
                    # this calculates the percentage difference between the target bitrate and resulting bitrate, and rounds it up in 0.5 steps

                    $CurrentRetryEncodingPercentageLowAmount = ([math]::Abs($TargetVideoSize_MiB - $ResultingVideoSize_MiB) / (($TargetVideoSize_MiB + $ResultingVideoSize_MiB) / 2)) * 100
                    $CurrentRetryEncodingPercentageLowAmount = [Math]::Ceiling($CurrentRetryEncodingPercentageLowAmount / 0.5) * 0.5

                    Write-Host ("Retrying to encode with {0:F2}% lower video bitrate (dynamic)..." -f $CurrentRetryEncodingPercentageLowAmount)
                }
                else {
                    $CurrentRetryEncodingPercentageLowAmount = $CurrentRetryEncodingPercentageLowAmount + $RetryEncodingPercentageLowAmount
                    Write-Host "Retrying to encode with $RetryEncodingPercentageLowAmount% lower video bitrate..."
                }
                $TargetVideoBitrate_kbps = $TargetVideoBitrate_kbps * (1 - ($CurrentRetryEncodingPercentageLowAmount / 100))
            }

            Remove-Item -LiteralPath $FinalOutputFile -Force -ErrorAction SilentlyContinue

            Write-Host ("Attempt $EncodingAttempts took $($EncodeAttempt_Stopwatch.Elapsed.ToString('hh\:mm\:ss')) (hh:mm:ss)")
            Write-Host "=== === Attempt $($EncodingAttempts+1) === ==="
        }
        else {
            Write-Warning ("Resulting file size ({0:F2} MiB) is over the target size. Automatic encoding retry is disabled! Use -retry if you want to enable it." -f $ResultingVideoSize_MiB)
            break
        }
    }
    else {
        break
    }

    $FFmpegArg_JustTrimming.Clear()
    $FFmpegArg_Pass1.Clear()
    $FFmpegArg_Pass2.Clear()
}
# End of encoding retry loop

Remove-Item -Recurse -Force -ErrorAction SilentlyContinue $PassLogDir

if ($EncodingAttempts -gt 1) { Write-Host ("Attempt $EncodingAttempts took $($EncodeAttempt_Stopwatch.Elapsed.ToString('hh\:mm\:ss')) (hh:mm:ss)") }

Write-Host ("Encoding took $($EncodeTotal_Stopwatch.Elapsed.ToString('hh\:mm\:ss')) (hh:mm:ss) in total")
Write-Information ("Output file size is {0:F2} MiB" -f $ResultingVideoSize_MiB)

Write-Host "=== === === Video Done! === === ==="
return $FinalOutputFile # return the output file path for other programs or scripts which use ff2ppress