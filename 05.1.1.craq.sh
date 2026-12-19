#PBS -l select=1:host=n12:ncpus=84:mem=2560GB
#PBS -q bix
#PBS -l walltime=48:00:00
#PBS -N SAMPLE_CLI_STEP_PBS
#PBS -o OUTPUT_FILE_PBS
#PBS -e ERROR_FILE_PBS
#PBS -m be
#PBS -M PBS_EMAIL

#kill execution at first error
set -euxo pipefail 

#for evaluating variables in ~/.pbsrc
source ~/.pbsrc

#load modules
module load app/miniconda/mamba
conda activate helper-tools
module load app/parallel/parallel

#resource parameters
THREADS=26
JOBS=3

#directories and files
WORKDIR="${TOMATO_PATH}/SAMPLE_CLI"
RAW_READS_GZ="${WORKDIR}/raw_reads/D260405-SAMPLE_CLI_HiFi.fastq.gz"
# FILTERED_READS="${WORKDIR}/raw_reads/dSAMPLE_CLI_filtered.fastq.gz"
ALL_RESULTS_DIR="${WORKDIR}/results"
CRAQ_CORRECT_DIR="__RESULTS_DIR__"
HIFIASM_DIR="${ALL_RESULTS_DIR}/03.hifiasm"
P_CONTIGS_IN="${HIFIASM_DIR}/dSAMPLE_CLI_primary_renamed.fa"
TEMP_DIR="${CRAQ_CORRECT_DIR}/${PBS_JOBID}_temp"
CRAQ="/new-home/25086138/my_environments/CRAQ/bin/craq"

run_craq() {
    local run_name="$1" ln="$2" lf="$3" q="$4"
    local output_root="${CRAQ_CORRECT_DIR}/output"
    local output_dir="${output_root}/${run_name}"
    local stderr_log="${output_root}/${run_name}.stderr.log"

    mkdir -p "${output_root}"
    [[ ! -e "${output_dir}" ]] || {
        echo "CRAQ output directory already exists; move it aside before rerunning: ${output_dir}" >&2
        return 2
    }
    perl "${CRAQ}" -g "${P_CONTIGS_IN}" -sms "${RAW_READS_GZ}" \
        -x map-hifi -b T -pl T \
        -t "${THREADS}" -ln "${ln}" -lf "${lf}" -q "${q}" \
        -D "${output_dir}" 2> "${output_dir}/craq.stderr.log"
}

export CRAQ RAW_READS_GZ P_CONTIGS_IN THREADS CRAQ_CORRECT_DIR
export -f run_craq

RUNS="${CRAQ_CORRECT_DIR}/craq_runs.tsv"
printf '%s\t%s\t%s\t%s\n' \
    default     2 0.75 20 \
    ln_1        1 0.75 20 \
    lf_0.65     2 0.65 20 \
    q_30        2 0.75 30 \
    all_changes 1 0.65 30 > "${RUNS}"

parallel -j "${JOBS}" --colsep '\t' \
    --joblog "${CRAQ_CORRECT_DIR}/craq_runs.joblog" --halt soon,fail=1 \
    run_craq {1} {2} {3} {4} < "${RUNS}"