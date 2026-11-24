function text=wpFormatDuration(seconds)
    if ~isfinite(seconds),text='unknown';return;end
    seconds=ceil(max(0,seconds));
    if seconds>=3600,minutes=ceil(seconds/60);text=sprintf('%dh %02dm',floor(minutes/60),mod(minutes,60));
    elseif seconds>=60,text=sprintf('%dm %02ds',floor(seconds/60),mod(seconds,60));
    else,text=sprintf('%ds',seconds);end
end
