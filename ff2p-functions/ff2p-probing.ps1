function Get-VideoBitrate {
    param(
        [Parameter(Mandatory)]$Video,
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
        [Parameter(Mandatory)]$Video,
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

function Get-VideoDuration {
    param(
        [Parameter(Mandatory)]$Video,
        [int]$VideoStream = 0,
        [string]$NullDevice
    )

    $Attempts = 0
    :durationprobe while ($null -eq $VideoDuration){
        $Attempts++
        switch ($Attempts) {
            1 {
                try { 
                    $VideoDuration = ffprobe -v error -select_streams v:$VideoStream -show_entries stream=duration -of default=noprint_wrappers=1:nokey=1 $Video
                    if ($VideoDuration -eq "N/A") { throw }
                }
                catch { $VideoDuration = $null }
            }
            2 {
                # some videos dont store the duration on a per video stream basis, so its harder to get the duration of a specific stream
                $StreamTagsJson =  ffprobe -v quiet -select_streams v:$VideoStream -print_format json -show_entries stream_tags $Video | ConvertFrom-Json

                $TagDurationFull = $StreamTagsJson.streams[0].tags.PSObject.Properties | Where-Object { $_.Name -like "DURATION*" } | Select-Object -Last 1 # mkv files may store the duration of a stream in a "stream" tag, but the "DURATION" tag name itself may have an suffix added to it (for example "DURATION-eng"), so im trying to account for most cases by doing this
                $TagDuration = $TagDurationFull.Value -replace '(\.\d{7})\d*$', '$1' # [TimeSpan]::Parse can only parse 7 digits for the second fractions. This limits the second fractions to 7 digits. Example duration: 00:23:41.920000000
                try {
                    $TagDurationParsed = [TimeSpan]::Parse($TagDuration)
                    $VideoDuration = $TagDurationParsed.TotalSeconds
                } 
                catch { $VideoDuration = $null }
            }
            3 {
                if ($VideoStream -ne 0){
                    Write-Warning "Attempting to use the `"format`" video duration, which may or may not result in inaccurate bitrate calculations for the selected video stream"
                }
                try { $VideoDuration = ffprobe -v error -show_entries format=duration -of default=noprint_wrappers=1:nokey=1 $Video }
                catch { $VideoDuration = $null }
            }
            default {
                return $null 
            }
        }
    }

    Write-Debug "Got the video stream duration in $Attempts attempt(s)."
    return [double]$VideoDuration
}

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
function Get-AutoTiles {
    param(
        [Parameter(Mandatory)][int]$VideoHeight,
        [Parameter(Mandatory)][int]$VideoWidth,
        [Parameter(Mandatory)][ref]$ResultingColumnLog2,
        [Parameter(Mandatory)][ref]$ResultingRowLog2,
        [int]$TargetPPT = 2000000
    )
    $ResultingColumnLog2.Value = 0
    $ResultingRowLog2.Value = 0

    $CurrentPPT = $VideoHeight * $VideoWidth
    $CurrentTileAspectRatio = $VideoWidth / $VideoHeight
    if ($VideoHeight -gt $VideoWidth) {
        # a lower than 1 ColumnSplitRatio prioritizes having more columns than rows. For svtav1 especially this seems to be the general recommendation. Though im assuming for vertical videos having more rows than columns would be better, hence why im setting the ColumnSplitRatio to 2 for vertical videos
        $ColumnSplitRatio = 2 } 
    else { $ColumnSplitRatio = 0.5 } 

    while ($CurrentPPT -ge ($TargetPPT * 4/3)){
        if ($CurrentTileAspectRatio -gt $ColumnSplitRatio){
            $ResultingColumnLog2.Value++
            $CurrentTileAspectRatio = $CurrentTileAspectRatio / 2
        }
        else {
            $ResultingRowLog2.Value++
            $CurrentTileAspectRatio = $CurrentTileAspectRatio * 2  
        }
        $CurrentPPT = $CurrentPPT / 2
    }

    #Write-Debug "ResultingColumnLog2: $($ResultingColumnLog2.Value)"
    #Write-Debug "ResultingRowLog2: $($ResultingRowLog2.Value)"
}