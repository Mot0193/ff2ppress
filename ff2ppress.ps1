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

# --- Functions ---
function ConvertTo-Seconds {
    param([Parameter(Mandatory)][string]$Timestamp)

    if ($Timestamp -eq "end"){
        if ($StartingVideoDuration_sec -gt 0){
            return $StartingVideoDuration_sec
        } else {
            throw "Cant use 'end' as a timestamp when the duration of the video isn't known"
        }
    }

    $TimestampParts = $Timestamp.Split(":")
    
    # you can tell the type of timestamp format that was used from the number of parts it has
    switch ($TimestampParts.Count) {
        1 { # e.g "90"
            return [double]$TimestampParts[0]
        }
        2 { # e.g "1:30" 
            return ([double]$TimestampParts[0] * 60) + [double]$TimestampParts[1]
        }
        3 { # e.g "0:01:30" or "0:01:30.500". The decimal point number should be miliseconds not fractions.
            return ([double]$TimestampParts[0] * 3600) + ([double]$TimestampParts[1] * 60) + [double]$TimestampParts[2]
        }
        default {
            throw "Invalid timestamp format: $Timestamp"
        }
    }
}

function Repair-SplitColonTokens {
    param([string[]]$Tokens)

    $fixed = [System.Collections.Generic.List[string]]::new()

    $i = 0
    while ($i -lt $Tokens.Count) {
        $tok = $Tokens[$i]
        
        if ($tok -match '^-[\w]+:$' -and ($i + 1) -lt $Tokens.Count) {
            $fixed.Add($tok + $Tokens[$i + 1])
            $i += 2
        } else {
            $fixed.Add($tok)
            $i += 1
        }
    }
    return $fixed.ToArray()
}

function Convert-MergeableAliases {
    param(
        [Parameter(Mandatory)]
        [System.Collections.Generic.List[string]]$ArgList,
        [Parameter(Mandatory)]
        [hashtable]$AliasMap
    )

    for ($i = 0; $i -lt $ArgList.Count; $i++) {
        if ($AliasMap.ContainsKey($ArgList[$i])) {
            $ArgList[$i] = $AliasMap[$ArgList[$i]]
        }
    }
}

function Merge-FfmpegDuplicateArgs {
    param(
        [Parameter(Mandatory)]
        [System.Collections.Generic.List[string]]$ArgList,
        [Parameter(Mandatory)]
        [string[]]$MergeableArgs,
        [string[]]$Separator = ","
    )

    $MergedArgList = [System.Collections.Generic.List[string]]::new()

    $FoundMergeableArgs = @{}

    for ($i = 0; $i -lt $ArgList.Count; $i++) {

        if ($MergeableArgs -contains $ArgList[$i]){

            if ($FoundMergeableArgs.ContainsKey($ArgList[$i])){
                $FoundMergeableArgs[$ArgList[$i]] += $ArgList[$i+1]
            }
            else {
                $FoundMergeableArgs.Add($ArgList[$i], @($ArgList[$i+1]))
            }
        }
    }

    $EmittedArg = @{}
    for ($i = 0; $i -lt $ArgList.Count; $i++) {

        if ($MergeableArgs -contains $ArgList[$i]){
            if (-not $EmittedArg.ContainsKey($ArgList[$i])) {
                $MergedArgList.Add($ArgList[$i])
                $MergedArgList.Add(($FoundMergeableArgs[$ArgList[$i]] -join "$Separator"))
                $EmittedArg[$ArgList[$i]] = $true
            }
            $i++
        }
        else {
            $MergedArgList.Add($ArgList[$i])
        }
    }

    $ArgList.Clear()
    $ArgList.AddRange($MergedArgList)
}

function Get-VideoBitrate {
    param(
        [Parameter(Mandatory)]
        [System.Collections.Generic.List[string]]$Video,
        [int]$VideoStream,
        [double]$VideoDuration,
        [string]$NullDevice
    )

    $Attempts = 0

    while (-not $VideoBitrate){
        $Attempts++
        switch ($Attempts) {
            1 {
                try { $VideoBitrate = (ffprobe -v error -select_streams v:$VideoStream -show_entries stream=bit_rate -of default=noprint_wrappers=1:nokey=1 $Video) / 1000 }
                catch { $VideoBitrate = $null }
            }
            2 {
                [float]$VideoSize_KiB = (ffmpeg -i $Video -map 0:v:$VideoStream -c copy -f null $NullDevice 2>&1 | Out-String -Stream | Select-String -Pattern 'video:(\d+)KiB').Matches[0].Groups[1].Value
                $VideoBitrate = ($VideoSize_KiB * 8.192) / $VideoDuration
            }
            default {
                return $null
            }
        }
    }

    Write-Debug "Got video bitrate in $Attempts attempt(s)"
    return [double]$VideoBitrate
}

function Get-AudioBitrate {
    param(
        [Parameter(Mandatory)]
        [System.Collections.Generic.List[string]]$Video,
        [int]$AudioStream,
        [double]$VideoDuration,
        [string]$NullDevice
    )

    $Attempts = 0

    while (($AudioBitrate -eq "N/A") -or -not $AudioBitrate){
        $Attempts++
        switch ($Attempts) {
            1 {
                try { $AudioBitrate = (ffprobe -v error -select_streams a:$AudioStream -show_entries stream=bit_rate -of default=noprint_wrappers=1:nokey=1 $Video) / 1000 }
                catch { $AudioBitrate = $null }
            }
            2 {
                try { [float]$AudioSize_KiB = (ffmpeg -i $Video -map 0:a:$AudioStream -c copy -f null $NullDevice 2>&1 | Out-String -Stream | Select-String -Pattern 'audio:(\d+)KiB').Matches[0].Groups[1].Value }
                catch { $AudioBitrate = $null }
                $AudioBitrate = ($AudioSize_KiB * 8.192) / $VideoDuration
            }
            default {
                return $null
            }
        }
    }

    Write-Debug "Got audio bitrate in $Attempts attempt(s)"
    return [double]$AudioBitrate
}

function Write-ConsoleProgressBar {
    param(
        [Parameter(Mandatory)][double]$CurrentTime,
        [Parameter(Mandatory)][double]$EndTime,
        [System.Diagnostics.Stopwatch]$Pass1Stopwatch = $null,
        [System.Diagnostics.Stopwatch]$Pass2Stopwatch = $null,

        [int]$PassNumber = 1,
        [int]$BarWidth = 40,
        [char]$Empty_Fill = " ",
        [char]$PassOne_Fill = "░",
        [char]$PassTwo_Fill = "▓"
    )

    $PercentageCompleteRatio = [math]::Clamp($($CurrentTime / $EndTime), 0.0, 1.0)

    $SegmentsFilled = [int][math]::Round($BarWidth * $PercentageCompleteRatio)
    $SegmentsEmpty = $BarWidth - $SegmentsFilled

    [string]$PercentageComplete = [System.Math]::Round($PercentageCompleteRatio * 100)
    # the percentage can vary between 1 and 3 characters (1-9%; 10-99%; 100%). This adds spaces so the percentage string is always 3 characters long, so everything stays aligned and looking nice
    $PrintPercentage = $PercentageComplete + [string]' ' * (3 - $PercentageComplete.Length)

    try {
        $Pass1ElapsedTimestamp = $Pass1Stopwatch.Elapsed.ToString('hh\:mm\:ss')
    }
    catch {
        $Pass1ElapsedTimestamp = "N/A"
    }

    try {
        $Pass2ElapsedTimestamp = $Pass2Stopwatch.Elapsed.ToString('hh\:mm\:ss')
    }
    catch {
        $Pass2ElapsedTimestamp = "N/A"
    }


    switch ($PassNumber){
        0 {
            # pass 0 is used for pass 2, but if pass 1 was skipped. For example when NVENC encoders are used
            $ProgressBar = ([string]$PassTwo_Fill * $SegmentsFilled) + ([string]$Empty_Fill * $SegmentsEmpty)
        }
        1 {
            $ProgressBar = ([string]$PassOne_Fill * $SegmentsFilled) + ([string]$Empty_Fill * $SegmentsEmpty)
        }
        2 {
            $ProgressBar = ([string]$PassTwo_Fill * $SegmentsFilled) + ([string]$PassOne_Fill * $SegmentsEmpty)
        }
    }

    Write-Host -NoNewline ("`r{0}▏{1}% | Pass 1: {2} | Pass 2: {3}" -f $ProgressBar, $PrintPercentage, $Pass1ElapsedTimestamp, $Pass2ElapsedTimestamp)
    #Write-Host -NoNewline ("`r{0}▏{1}% Pass {2}" -f $ProgressBar, $PrintPercentage, $PassNumber)
}

function Invoke-FFmpeg {
    param(
        [Parameter(Mandatory)][System.Collections.Generic.List[string]]$FFmpegArgList,
        [Parameter(Mandatory)][double]$VideoDuration,
        [Parameter(Mandatory)][int]$PassNumber,
        [System.Diagnostics.Stopwatch]$Pass1Stopwatch = $null,
        [System.Diagnostics.Stopwatch]$Pass2Stopwatch = $null,
        [ref]$Frames = $null,
        [bool]$UseProgressBar = $true
    )
    
    $FFmpeg_Process = [System.Diagnostics.Process]::new()
    $FFmpeg_PSI = [System.Diagnostics.ProcessStartInfo]::new('ffmpeg')
    foreach ($arg in $FFmpegArgList) { $FFmpeg_PSI.ArgumentList.Add($arg) }
    
    if ($UseProgressBar){
        $FFmpeg_PSI.UseShellExecute = $false
        $FFmpeg_PSI.CreateNoWindow = $true
        # redirect stdout to be able to read ffmpeg's -progress output, so our own loading bar can be drawn
        $FFmpeg_PSI.RedirectStandardOutput = $true
        $FFmpeg_PSI.RedirectStandardError = $true

        $FFmpeg_Process = [System.Diagnostics.Process]::new()
        $FFmpeg_Process.StartInfo = $FFmpeg_PSI

        $StdErr_Lines = [System.Collections.Generic.List[string]]::new()
        $StdErr_SourceId = "ffmpeg_stderr_$([guid]::NewGuid())"
        # Subscribe to ErrorDataReceived so ffmpeg errors can still be read
        $null = Register-ObjectEvent -InputObject $FFmpeg_Process -EventName ErrorDataReceived -SourceIdentifier $StdErr_SourceId -MessageData $StdErr_Lines -Action {
            if ($EventArgs.Data) { 
                #Write-Host "`n$($EventArgs.Data)"
                $Event.MessageData.Add($EventArgs.Data)
            }
        }

        try {
            $null = $FFmpeg_Process.Start()
            $FFmpeg_Process.BeginErrorReadLine()

            $HighestCurrentTime = 0
            while (-not $FFmpeg_Process.StandardOutput.EndOfStream){
                $StdOut_Line = $FFmpeg_Process.StandardOutput.ReadLine()
                #Write-Host "`n$StdOut_Line P$PassNumber"
                if ([string]::IsNullOrEmpty($StdOut_Line)) { continue }
                
                if ($PassNumber -le 1){
                    if ($StdOut_Line -match "^frame=(.*)"){
                        # ffmpeg's out_time is often inaccurate for the final (2nd) pass, causing the reported time to jump backwards (see below). Its also inconsistent when trimming a video (e.g when trimming from the 5th second to the 10th: pass1's out_time correctly starts from 0 and goes to 5 seconds, but on pass 2 out_time starts from 5 and goes to 10)
                        # during the 1st pass, take note of how many frames were been encoded in total. The amount frames the video has will be used as a substitute for out_time on pass 2.
                        $Frames.Value = $Matches[1]
                    }
                    if (($StdOut_Line -match "^out_time_ms=(.*)") -and -not($Matches[1] -eq "N/A")){
                        #Write-Host "`n$StdOut_Line"
                        $CurrentTime = $Matches[1] / 1000000

                        # ffmpeg's out_time is not always accurate, sometimes the out_time jumps backwards, which makes the progress bar also jump. HighestCurrentTime keeps track of the highest seen time, to at least make the progress bar freeze rather than go backwards
                        # with software encoders, the 1st pass doesnt seem to have this issue. Pass 2 gets around this issue entirely by using the frames recorded from pass 1 (see above). From testing this issue should only be noticeable when using software encoders, which dont have a "1st pass" where we can record the number of frames from.
                        if (-not($CurrentTime -gt $HighestCurrentTime)){
                            $CurrentTime = $HighestCurrentTime
                        } else { $HighestCurrentTime = $CurrentTime }

                        Write-ConsoleProgressBar -CurrentTime $CurrentTime -EndTime $VideoDuration -PassNumber $PassNumber -Pass1Stopwatch $Pass1Stopwatch -Pass2Stopwatch $Pass2Stopwatch
                    }
                }
                if ($PassNumber -ge 2){
                    if (-not $null -eq $Frames){
                        if ($StdOut_Line -match "^frame=(.*)"){
                            $FramesP2 = $Matches[1]
                            # Write-ConsoleProgressBar doesnt care that currenttime and endtime arent technically video durations in seconds. Using the current encoded frames and the maximum amount of frames known from pass1 will have the same effect.
                            Write-ConsoleProgressBar -CurrentTime $FramesP2 -EndTime $Frames -PassNumber $PassNumber -Pass1Stopwatch $Pass1Stopwatch -Pass2Stopwatch $Pass2Stopwatch
                        }
                    }
                }
            }
            $FFmpeg_Process.WaitForExit()
        }
        finally {
            if (-not $FFmpeg_Process.HasExited){
                $FFmpeg_Process.Kill($true)
            }
        }

        if ($FFmpeg_Process.ExitCode -ne 0) {
            # if ffmpeg exits with an error, write the exit code
            Write-Host ""
            Write-Error "ffmpeg exited with code $($FFmpeg_Process.ExitCode)"
            # print ffmpeg's error
            Write-Host $($StdErr_Lines -join [Environment]::NewLine) -ForegroundColor Red
            return $FFmpeg_Process.ExitCode
        }

        Unregister-Event -SourceIdentifier $StdErr_SourceId
        Remove-Job -Name $StdErr_SourceId -Force # Register-ObjectEvent also creates a job apparently, which we can remove after we've unsubscribed.
    }
    else {
        $FFmpeg_Process.StartInfo = $FFmpeg_PSI

        if ($PassNumber -eq 1){
            Write-Host "Start 1st pass..."
        }
        else {
            Write-Host "Start final pass..."
        }
        try {
            $null = $FFmpeg_Process.Start()
            $FFmpeg_Process.WaitForExit()
        }
        finally {
            if (-not $FFmpeg_Process.HasExited){
                $FFmpeg_Process.Kill($true)
            }
        }
    }

    return $FFmpeg_Process.ExitCode
}

# --- End of functions ---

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
$GetVideoDurationAttempts = 0
:durationprobe while ($null -eq $StartingVideoDuration_sec){
    $GetVideoDurationAttempts++
    switch ($GetVideoDurationAttempts) {
        1 {
            try { [double]$StartingVideoDuration_sec = ffprobe -v error -select_streams v:$InputVideoStream -show_entries stream=duration -of default=noprint_wrappers=1:nokey=1 $InputVideo }
            catch { $StartingVideoDuration_sec = $null }
        }
        2 {
            # some videos dont store the duration on a per video stream basis, so its harder to get the duration of a specific stream
            $StreamTagsJson =  ffprobe -v quiet -select_streams v:$InputVideoStream -print_format json -show_entries stream_tags $InputVideo | ConvertFrom-Json

            $TagDurationFull = $StreamTagsJson.streams[0].tags.PSObject.Properties | Where-Object { $_.Name -like "DURATION*" } | Select-Object -Last 1 # mkv files may store the duration of a stream in a "stream" tag, but the "DURATION" tag name itself may have an suffix added to it (for example "DURATION-eng"), so im trying to account for most cases by doing this
            $TagDuration = $TagDurationFull.Value -replace '(\.\d{7})\d*$', '$1' # [TimeSpan]::Parse can only parse 7 digits for the second fractions. This limits the second fractions to 7 digits. Example duration: 00:23:41.920000000
            try {
                $TagDurationParsed = [TimeSpan]::Parse($TagDuration)
                [double]$StartingVideoDuration_sec = $TagDurationParsed.TotalSeconds
            } 
            catch { $StartingVideoDuration_sec = $null }
        }
        3 {
            Write-Warning "Attempting to use the `"format`" video duration, which may or may not result in inaccurate bitrate calculations for the selected video stream"
            try { [double]$StartingVideoDuration_sec = ffprobe -v error -show_entries format=duration -of default=noprint_wrappers=1:nokey=1 $InputVideo }
            catch { $StartingVideoDuration_sec = $null }
        }
        default {
            if ($PSBoundParameters.ContainsKey("TargetVideoTrim")){
                Write-Warning "Could not get the duration of the input video, but the duration will be known via -trim."
                break durationprobe
            }
            else {
                Write-Error "Could not get the duration of the input video."
                exit 1
            }  
        }
    }
}
Write-Debug "Got the video stream duration in $GetVideoDurationAttempts attempt(s)."

# Calculate the duration of the video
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
    $TargetVideoDuration_sec = $StartingVideoDuration_sec
}

# Probe audio bitrate
$AudioStreamsExist = [bool](ffprobe -v error -select_streams a -show_entries stream=index -of csv $InputVideo)
if ($AudioStreamsExist){
    $StartingAudioBitrate_kbps = Get-AudioBitrate $InputVideo $InputAudioStream $StartingVideoDuration_sec $NullDevice
    if (-not $StartingAudioBitrate_kbps){
        Write-Warning "Could not get the audio bitrate of the input video."
    }
}
else {
    $StartingAudioBitrate_kbps = $null
}

# Probe video bitrate
$VideoStreamsExist = [bool](ffprobe -v error -select_streams v -show_entries stream=index -of csv $InputVideo)
if ($VideoStreamsExist){
    $StartingVideoBitrate_kbps = Get-VideoBitrate $InputVideo $InputVideoStream $StartingVideoDuration_sec $NullDevice
    if (-not $StartingVideoBitrate_kbps){
        Write-Warning "Could not get the video bitrate of the input video."
    }
} 
else {
    Write-Error "Input file has no video streams!"
    exit 1
}

$TargetAudioEncoder = $SelectedAudioEncoder
if ($StartingAudioBitrate_kbps -and ($StartingAudioBitrate_kbps -le $TargetAudioBitrate_kbps)) {
    if (-not $ForceAudioEncoding) {
        Write-Warning "The input audio bitrate is already below the target ($StartingAudioBitrate_kbps`kbps < $TargetAudioBitrate_kbps`kbps). Copying audio, wont transcode."
        $TargetAudioEncoder = "copy"
    }
    else {
        Write-Warning "Audio bitrate of the input video is lower than the target bitrate. Using $StartingAudioBitrate_kbps`kbps instead of $TargetAudioBitrate_kbps`kbps"
    }
    $TargetAudioBitrate_kbps = $StartingAudioBitrate_kbps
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
    "libsvtav1"  = @{ Valid = 0 .. 13; Default = "5"; EncParamsCompatible = $true; DefaultExtraArgs = @("-svtav1-params", "lookahead=42") }

    "hevc_nvenc" = @{ Valid = "p1","p2","p3","p4","p5","p6","p7"; Default = "p7"; Skip1Pass = $true; DefaultExtraArgs = @("-multipass", "fullres") }
    "h264_nvenc" = @{ Valid = "p1","p2","p3","p4","p5","p6","p7"; Default = "p7"; Skip1Pass = $true; DefaultExtraArgs = @("-multipass", "fullres") }
    "av1_nvenc"  = @{ Valid = "p1","p2","p3","p4","p5","p6","p7"; Default = "p7"; Skip1Pass = $true; DefaultExtraArgs = @("-multipass", "fullres") }

    "hevc_amf" = @{ Valid = "speed","balanced","quality","high_quality"; Default = "high_quality" }
    "h264_amf" = @{ Valid = "speed","balanced","quality","high_quality"; Default = "high_quality" }
    "av1_amf" = @{ Valid = "speed","balanced","quality","high_quality"; Default = "high_quality" }

    "libaom-av1" = @{ Valid = 0 .. 8; Default = "8"; UsesCpuUsed = $true; EncParamsCompatible = $true; DefaultExtraArgs = @("-row-mt", "1") }
    "libvpx-vp9" = @{ Valid = -8 .. 8; Default = "4"; UsesCpuUsed = $true; DefaultExtraArgs = @("-row-mt", "1") }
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

        if ($PSBoundParameters.ContainsKey("TargetVideoTrim")) {
            $FFmpegArg_JustTrimming.AddRange( [string[]]@("-ss", $TargetVideoTrimStart ) )

            if (-not($TargetVideoTrimEnd -eq "end")){
                $FFmpegArg_JustTrimming.AddRange( [string[]]@("-to", $TargetVideoTrimEnd) )
            }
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

        if ($AudioEncoders.Contains($TargetAudioEncoder)) {
            $FFmpegArg_Pass1.Add("-an") # discard audio on the 1st pass

            if ($TargetAudioBitrate_kbps -eq 0){
                $FFmpegArg_Pass2.Add("-an")
                Write-Host "Target Audio Bitrate is 0. Audio stream will be discared."
            }
            else {
                $FFmpegArg_Pass2.AddRange( [string[]]@("-c:a", $TargetAudioEncoder, "-b:a", "$TargetAudioBitrate_kbps`k") )
            }
        }
        else {
            Write-Error "Unknown/Unavailable audio encoder. Check the available encoders in readme."
            exit 1
        }
        
        if ($EncoderInfo.ContainsKey("DefaultExtraArgs")){
            # add extra arguments if they exist in the EncoderPresetInfo table. For example, for libaom-av1 and libvpx-vp9, enable -row-mt; For nvenc encoders enable CBR and multipass
            $FFmpegArg_Pass1.AddRange([string[]]$EncoderInfo.DefaultExtraArgs)
            $FFmpegArg_Pass2.AddRange([string[]]$EncoderInfo.DefaultExtraArgs)
        }

        $FFmpegArg_Pass1.AddRange( [string[]]@("-map", "0:v:$InputVideoStream") )
        $FFmpegArg_Pass2.AddRange( [string[]]@("-map", "0:v:$InputVideoStream") )

        #$FFmpegArg_Pass1.AddRange( [string[]]@("-map", "0:a:$InputAudioStream") ) # audio is discarded on the 1st pass
        if ($TargetAudioBitrate_kbps -ne 0) { $FFmpegArg_Pass2.AddRange( [string[]]@("-map", "0:a:$InputAudioStream") ) }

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

        if ($PSBoundParameters.ContainsKey("TargetVideoTrim")) {
            $FFmpegArg_Pass1.AddRange( [string[]]@("-ss", $TargetVideoTrimStart ) )
            $FFmpegArg_Pass2.AddRange( [string[]]@("-ss", $TargetVideoTrimStart ) )

            if (-not($TargetVideoTrimEnd -eq "end")){
                $FFmpegArg_Pass1.AddRange( [string[]]@("-to", $TargetVideoTrimEnd) )
                $FFmpegArg_Pass2.AddRange( [string[]]@("-to", $TargetVideoTrimEnd) )
            }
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


            # merge video and audio filters. In this case the script's own "scale" video filters will get merged with any user-selected filters
            Merge-FfmpegDuplicateArgs $FFmpegArg_Pass1 @("-vf", "-af")
            Merge-FfmpegDuplicateArgs $FFmpegArg_Pass2 @("-vf", "-af")
        }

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
        [int]$EncodedFramesNumber = 0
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
Write-Host ("Output file size is {0:F2} MiB" -f $ResultingVideoSize_MiB)

Write-Host "=== === === Video Done! === === ==="
return $FinalOutputFile # return the output file path for other programs or scripts which use ff2ppress