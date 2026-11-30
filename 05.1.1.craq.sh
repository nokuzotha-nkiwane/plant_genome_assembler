#PBS -l ncpus=26
#PBS -l mem=40GB
#PBS -q bix
#PBS -l walltime=30:00:00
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

#resource parameters
THREADS=26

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

#run craq command
perl "${CRAQ}" -g "${P_CONTIGS_IN}" -sms "${RAW_READS_GZ}" \
    -x map-hifi -b T -pl T \
    -t "${THREADS}" -D "${CRAQ_CORRECT_DIR}/output"