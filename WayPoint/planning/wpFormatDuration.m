function text=wpFormatDuration(seconds)
    if ~isfinite(seconds),text='unknown';return;end
    seconds=ceil(max(0,seconds));
    if seconds>=3600
        minutes=ceil(seconds/60);
        text=sprintf('%dhr %d min',floor(minutes/60),mod(minutes,60));
    elseif seconds>=60
        text=sprintf('%d min %d s',floor(seconds/60),mod(seconds,60));
    else
        text=sprintf('%d s',seconds);
    end
end
