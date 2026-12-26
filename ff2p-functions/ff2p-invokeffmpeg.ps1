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
        [char]$PassTwo_Fill = "▓",
        [char]$Loading_Fill = "▒"
    )

    $PercentageCompleteRatio = [math]::Clamp($($CurrentTime / $EndTime), 0.0, 1.0)

    $SegmentsFilled = [int][math]::Round($BarWidth * $PercentageCompleteRatio)
    $SegmentsEmpty = $BarWidth - $SegmentsFilled

    [string]$PercentageComplete = [System.Math]::Round($PercentageCompleteRatio * 100)
    # the percentage can vary between 1 and 3 characters (1-9%; 10-99%; 100%). This adds spaces so the percentage string is always 3 characters long, so everything stays aligned and looking nice
    $PrintPercentage = $PercentageComplete + [string]' ' * (3 - $PercentageComplete.Length)

    try { $Pass1ElapsedTimestamp = $Pass1Stopwatch.Elapsed.ToString('hh\:mm\:ss') }
    catch { $Pass1ElapsedTimestamp = "N/A" }

    try { $Pass2ElapsedTimestamp = $Pass2Stopwatch.Elapsed.ToString('hh\:mm\:ss') }
    catch { $Pass2ElapsedTimestamp = "N/A" }

    $BackgroundFill = $Empty_Fill
    $CurrentPassStopwatch = $Pass2Stopwatch
    switch ($PassNumber){
        0 {
            # pass 0 is used for pass 2, but if pass 1 was skipped. For example when NVENC encoders are used
            $ForegroundFill = $PassTwo_Fill
        }
        1 {
            $ForegroundFill = $PassOne_Fill
            $CurrentPassStopwatch = $Pass1Stopwatch
        }
        2 {
            $BackgroundFill = $PassOne_Fill
            $ForegroundFill = $PassTwo_Fill
        }
    }
    
    if ($CurrentTime -eq 0 -and $CurrentPassStopwatch.Elapsed.TotalSeconds -gt 2){
        # Dont immediately draw this animation. Wait 2 seconds to make sure CurrentTime is actually "stuck" at 0
        # "Loading" animation if the current time is stuck at 0. This can trigger for encoders which dont report any ffmpeg stats (such as libaom-av1 for the 1st pass), or it can happen naturally on other encoders with a very slow preset
        $LoadFillWidth = [math]::Max(1, [math]::Floor($BarWidth / 5))

        $HeadPosition = [math]::Floor(($CurrentPassStopwatch.Elapsed.TotalMilliseconds - 3000) / 100) % ($BarWidth + $LoadFillWidth * 2) # the "head" (end) of the scrolling block
        # - 3000ms so we can account for the delay between this timer starting, and when it is currently read. This helps make the "load" block begin at the start of the bar. Its not perfect but good enough
        # Divide the elapsed time by 100ms to make the dividend of the modulo smaller, which in terms "slows down" the block by making it's jump steps smaller
        # Multiplying $LoadFillWidth by 2 makes the block begins/ends more "off screen" so it doesnt immediately begin at the start once it fully gets off screen

        $Chars = ([string]$BackgroundFill * $BarWidth).ToCharArray()

        for ($i = 0; $i -lt $LoadFillWidth; $i++) {
            $StartPosition = $HeadPosition - $i
            if ($StartPosition -ge 0 -and $StartPosition -lt $BarWidth){
                $Chars[$StartPosition] = $Loading_Fill
            }
        }

        $ProgressBar = -join $Chars
    }
    else {
        $ProgressBar = ([string]$ForegroundFill * $SegmentsFilled) + ([string]$BackgroundFill * $SegmentsEmpty)
    }

    Write-Host -NoNewline ("`r{0}▏{1}% | Pass 1: {2} | Pass 2: {3}" -f $ProgressBar, $PrintPercentage, $Pass1ElapsedTimestamp, $Pass2ElapsedTimestamp)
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

            $UseFrames = $Frames.Value -gt 0 # $Frames.Value starts out at 0 for the 1st pass, but it can also be 0 if the 1st pass failed to record any frames (for example when libaom-av1 is used). In this case, we can fallback to using out_time_ms as the $CurrentTime 
            $EndTime = if ($UseFrames) { $Frames.Value } else { $VideoDuration }
            $CurrentTime = 0

            while (-not $FFmpeg_Process.StandardOutput.EndOfStream) {
                $StdOut_Line = $FFmpeg_Process.StandardOutput.ReadLine()
                #Write-Host "`n$StdOut_Line P$PassNumber"

                switch -Regex ($StdOut_Line){
                    '^out_time_ms=(\d+)' {
                        # ffmpeg's out_time is not always accurate, sometimes the out_time jumps backwards, which makes the progress bar also jump. Using [math]::Max only keeps the highest seen out_time to at least make the progress bar freeze rather than go backwards
                                
                        if (-not $UseFrames) {
                            $CurrentTime = [math]::Max($CurrentTime, $Matches[1] / 1000000)
                        }
                    }
                    '^frame=\s*(\d+)' {
                        # ffmpeg's out_time is often inaccurate for the final (2nd) pass, causing the reported time to jump backwards. Its also inconsistent when trimming a video (e.g when trimming from the 5th second to the 10th: pass1's out_time correctly starts from 0 and goes to 5 seconds, but on pass 2 out_time starts from 5 and goes to 10)
                        # during the 1st pass, take note of how many frames were been encoded in total. The amount frames the video has will be used as a substitute for out_time on pass 2.

                        if ($PassNumber -eq 1) { $Frames.Value = [int]$Matches[1] } # on the 1st pass just pass record frames
                        elseif ($PassNumber -eq 2 -and $UseFrames) { $CurrentTime = [int]$Matches[1] } # on the 2nd pass, if the 1st pass successfully recorded the max frames ($Frames.Value isnt 0), use the current encded frames as the current time
                    }
                    '^progress=' {
                        # ffmpeg stats ends with this line, so only redraw the progress bar once per update
                        #Write-Debug "`nBar endtime: $EndTime"
                        #Write-Debug "Bar currenttime: $CurrentTime"
                        Write-ConsoleProgressBar -CurrentTime $CurrentTime -EndTime $EndTime -PassNumber $PassNumber -Pass1Stopwatch $Pass1Stopwatch -Pass2Stopwatch $Pass2Stopwatch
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