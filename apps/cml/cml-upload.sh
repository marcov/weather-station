#!/bin/bash

set -euo pipefail

#
# Uploads on CML FTP server wview-generated data
#

declare -r scripts_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" >/dev/null 2>&1 && pwd)"

declare -r cml_ftp_server="ftp.centrometeolombardo.com"
declare -i -r ftp_port=21

declare -r data_dir="${1}"

#
# The base set of FTP commands. These are the files always uploaded, and
# FTP setup commands.
#
declare -r ftpBaseCmds="${scripts_dir}/ftp_commands.txt"

#
# NOTE: make sure this matches the paths specified in ftpBaseCmds!
#
declare -r cml_upload_path="${data_dir}/cml-upload"
#
# The full set of FTP commands, login info + base upload + NOAA upload + quit
# NOAA are sent only periodically.
#
declare -r ftpSendCmds="/tmp/cml_ftp_commands.txt"

#
# CML expects a 300x180 WView image. It extracts the plot, value labels
# and time labels separately, then assembles them into a 288x155 tile.
#
declare -r scaled_resolution=300x180

################################################################################

upload_needed_or_exit() {
    if [[ -z ${cml_ftp_user} ]] || [[ -z ${cml_ftp_pwd} ]]; then
        echo "No FTP upload credentials -- nothing to do"
        exit 1
    fi

    if cmp -s "${data_dir}"/tempday.png "${data_dir}"/tempday_last.png; then
        echo "Content has not changed -- nothing to do"
        exit 1
    fi

    cp "${data_dir}"/tempday.png "${data_dir}"/tempday_last.png
}

resize_pngs() {
    echo "Creating resized image for proper rendering on CML website"
    local img value_labels_x
    for img in "${data_dir}"/*day.png; do
        value_labels_x=6
        if [[ ${img##*/} == baromday.png ]]; then
            value_labels_x=1
        fi

        # Crop at the Seasons skin's native size so each chart region is
        # resampled once. Match the label backgrounds to CML's white dividers.
        convert "${img}" -resize '400x240!' -write mpr:chart +delete \
            -size "${scaled_resolution}" xc:white \
            \( mpr:chart -crop 330x188+51+19 +repage -resize '264x135!' \) \
                -geometry +32+13 -composite \
            \( mpr:chart -crop 41x188+8+19 +repage -resize '22x135!' \
                -colorspace gray -level '0%,96%' \) \
                -geometry "+${value_labels_x}+13" -composite \
            \( mpr:chart -crop 400x17+0+207 +repage -resize '319x13!' \
                -colorspace gray -level '0%,96%' \) \
                -geometry -6+148 -composite \
            -depth 8 "${cml_upload_path}/${img##*/}"
    done
}

prepare_ftp_commands() {
    local fname=
    declare -r anno=`date +"%Y"`
    declare -r mese=`date +"%m"`
    declare -r giorno=`date +"%d"`
    declare -r ore=`date +"%H"`
    declare -r minuti=`date +"%M"`

    echo "Preparing FTP upload: $ore:$minuti - $giorno/$mese/$anno"

    rm -f ${ftpSendCmds}
    echo "user ${cml_ftp_user} ${cml_ftp_pwd}" >> ${ftpSendCmds}
    cat ${ftpBaseCmds} >> ${ftpSendCmds}

    # This assumes the script runs every 5 minutes ...
    if (( 10#${ore} == 0 )) && (( 10#${minuti} > 10 )) && (( 10#${minuti} < 18 )); then
        echo "Daily NOAA data upload: $ore:$minuti"

        echo "cd private" >> ${ftpSendCmds}

        # On day 1, ALSO upload prev month NOAA data.
        if (( 10#$giorno == 1 )); then

            # Get prev month and prev year
            if (( 10#$mese == 1 )); then
                yesterday_month="12"
                yesterday_year=`expr $anno - 1`
            else
                yesterday_month=`expr $mese - 1`
                if (( 10#$yesterday_month < 10 )); then
                    yesterday_month="0$yesterday_month"
                fi
                yesterday_year=$anno
            fi

            echo "NOAA data upload prev month: $ore:$minuti - $yesterday_month/$yesterday_year"

            fname="NOAA-$yesterday_year-$yesterday_month.txt"
            echo "put NOAA/${fname} ${fname} " >> ${ftpSendCmds}
            touch /tmp/${fname}.stamp

            fname="NOAA-$yesterday_year.txt"
            echo "put NOAA/${fname} ${fname}" >> ${ftpSendCmds}
            touch /tmp/${fname}.stamp
        else
            echo "NOAA data upload curr month: $ore:$minuti - $mese/$anno"
            fname="NOAA-$anno-$mese.txt"
            echo "put NOAA/${fname} ${fname}" >> ${ftpSendCmds}
            touch /tmp/${fname}.stamp
        fi

        fname="NOAA-$anno.txt"
        echo "put NOAA/${fname} ${fname}" >> ${ftpSendCmds}
        touch /tmp/${fname}.stamp

        echo "cd .." >> ${ftpSendCmds}

    else
        echo "Normal upload - no NOAA: $ore:$minuti"
    fi

    echo "quit" >> ${ftpSendCmds}
}

################################################################################

if ! [[ -d ${data_dir} ]]; then
    echo "ERR: invalid data dir: ${data_dir}"
    exit 1
fi

upload_needed_or_exit

rm -rf "$cml_upload_path"
mkdir -p "$cml_upload_path"

resize_pngs
prepare_ftp_commands

# Commands are relative to data dir
pushd ${data_dir}
ftp -n -i ${cml_ftp_server} ${ftp_port} < ${ftpSendCmds}
popd
