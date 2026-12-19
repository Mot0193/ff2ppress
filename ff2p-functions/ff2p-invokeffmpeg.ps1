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