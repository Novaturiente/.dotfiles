#!/usr/bin/env bash
# Keeps novahome's adb connected to the MiTV and wakes the HDMI ARC soundbar when playback resumes.
# Run by tv-watch.service. Detail: NOTES.md.
TV=${TV_ADDR:-192.168.220.102:5555}
last=init
while :; do
    state=$(adb devices | awk -v t="$TV" '$1==t {print $2}')
    [ "$state" = "$last" ] || echo "TV $TV: ${state:-absent}"
    last=$state
    case $state in
        device)
            # Soundbar auto-standbys in long pauses and leaves System Audio Mode; "setsam on" makes
            # the TV send <System Audio Mode Request>, which wakes it.
            read -r playing sam < <(adb -s "$TV" shell '
                p=$(dumpsys audio | grep -c "state:started attr:AudioAttributes: usage=USAGE_MEDIA")
                s=$(dumpsys hdmi_control | grep -m1 -o "mSystemAudioActivated: [a-z]*")
                echo "$p ${s##* }"' 2>/dev/null | tr -d '\r')
            if [ "${playing:-0}" -gt 0 ] && [ "$sam" = false ]; then
                echo "media playing, soundbar off: waking it"
                if adb -s "$TV" shell cmd hdmi_control setsam on | grep -q 'Target not available'; then
                    # TV dropped the soundbar from its CEC device list; toggling CEC reruns discovery
                    echo "soundbar not in CEC list: restarting CEC, retrying"
                    adb -s "$TV" shell 'cmd hdmi_control cec_setting set hdmi_cec_enabled 0; sleep 2;
                        cmd hdmi_control cec_setting set hdmi_cec_enabled 1; sleep 8; cmd hdmi_control setsam on'
                fi
                sleep 30 # let the soundbar boot and re-establish ARC before checking again
            fi ;;
        unauthorized) ;; # waiting for "Allow USB debugging" on the TV; reconnecting would close the prompt
        *) # TV off or rebooted: the old entry goes offline, so drop it before reconnecting
            adb disconnect "$TV" >/dev/null 2>&1
            adb connect "$TV" >/dev/null 2>&1 ;;
    esac
    sleep 5
done
