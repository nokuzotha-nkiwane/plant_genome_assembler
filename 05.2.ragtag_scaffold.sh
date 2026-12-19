#!/bin/bash
#PBS -l select=1:host=n09:ncpus=72:mem=1200GB
#PBS -q bix
#PBS -l walltime=24:00:00
#PBS -N SAMPLE_CLI_STEP_PBS
#PBS -o OUTPUT_FILE_PBS
#PBS -e ERROR_FILE_PBS
#PBS -m be
#PBS -M PBS_EMAIL

{
#kill execution at first error
set -euxo pipefail

#for evaluating variables in ~/.pbsrc
source ~/.pbsrc

#load modules
module load app/miniconda/mamba
module load app/parallel/parallel
conda activate ragtag

#resource parameters
SCAFFOLD_THREADS=4
ALIGN_THREADS=36
SCAFFOLD_JOBS=5
ALIGN_JOBS=2

#directories and files
WORKDIR="${TOMATO_PATH}/SAMPLE_CLI"
REF_DIR="${TOMATO_PATH}/data/reference_data"
REF_GENOME="${REF_DIR}/SL5.0.unplaced_removed.fasta.gz"
ALL_RESULTS_DIR="${WORKDIR}/results"
RAGTAG_SCAFFOLD_DIR="__RESULTS_DIR__"
CRAQ_CORRECT_DIR="${ALL_RESULTS_DIR}/05.1.1.craq"
CRAQ_RUNS=(default ln_1 lf_0.65 q_30 all_changes)
FILTERED_READS="${WORKDIR}/raw_reads/filtered_reads/dSAMPLE_CLI_filtered_minlen7000.fastq.gz"
TEMP_DIR="${RAGTAG_SCAFFOLD_DIR}/${PBS_JOBID}_temp"

#make temp directory to fastas to so the original ones are accessible to other scripts
mkdir -p "${TEMP_DIR}"
mkdir -p "${RAGTAG_SCAFFOLD_DIR}"

#automatically remove TEMP_DIR whenever the script exits (normal or error)
trap 'rm -rf "${TEMP_DIR}"' EXIT

#copy reference fasta to temporary directory
cp "${REF_GENOME}" "${TEMP_DIR}/"

#unzip reference fasta
gzip -d "${TEMP_DIR}/$(basename "${REF_GENOME}")"

#reassign reference variable to its temporary directory version
REF_GENOME="${TEMP_DIR}/$(basename "${REF_GENOME}" .gz)"

#scaffold assemblies asm5
#run ragtag scaffold for a given (-f, -d) combination, into its own subdirectory
#run ragtag scaffold for a given (-f, -d) combination, into its own subdirectory
run_ragtag_scaffold() {
    local run_name="$1"
    local f_val="$2"
    local d_val="$3"
    local P_CONTIGS_IN="${CRAQ_CORRECT_DIR}/output/${run_name}/runAQI_out/out_correct.fa"
    local CRAQ_CONTIGS_IN="${TEMP_DIR}/${run_name}.out_correct.fa"
    local outdir="${RAGTAG_SCAFFOLD_DIR}/${run_name}/f${f_val}_d${d_val}"
    local prefix="SAMPLE_CLI.${run_name}.f${f_val}_d${d_val}"

    [[ -s "${P_CONTIGS_IN}" ]] || { echo "Missing CRAQ fasta: ${P_CONTIGS_IN}"; exit 1; }
    cp "${P_CONTIGS_IN}" "${CRAQ_CONTIGS_IN}"
    mkdir -p "${RAGTAG_SCAFFOLD_DIR}/${run_name}"

    ragtag.py scaffold --remove-small -f "${f_val}" -d "${d_val}" -i 0.5 \
        -a 0.5 -s 0.5 --mm2-params '-x asm5' -t "${SCAFFOLD_THREADS}" \
        -o "${outdir}" "${REF_GENOME}" "${CRAQ_CONTIGS_IN}" \
        || { echo "ragtag scaffold failed for ${run_name} -f ${f_val} -d ${d_val}"; exit 1; }

    #prefix all ragtag.py outputs with sample name and parameter combination
    for RAGTAG_OUT in "${outdir}"/ragtag.scaffold.*; do
        mv "${RAGTAG_OUT}" "${outdir}/${prefix}.$(basename "${RAGTAG_OUT}")"
    done
}

run_ragtag_for_run() {
    local run_name="$1"
    run_ragtag_scaffold "${run_name}" 15000 500000 \
        1> "${RAGTAG_SCAFFOLD_DIR}/${run_name}.ragtag.stdout.log" \
        2> "${RAGTAG_SCAFFOLD_DIR}/${run_name}.ragtag.stderr.log"
}

#parameter sweep
export CRAQ_CORRECT_DIR TEMP_DIR RAGTAG_SCAFFOLD_DIR REF_GENOME SCAFFOLD_THREADS
export -f run_ragtag_scaffold run_ragtag_for_run
parallel -j "${SCAFFOLD_JOBS}" --joblog "${RAGTAG_SCAFFOLD_DIR}/ragtag_scaffold.joblog" \
    --halt soon,fail=1 run_ragtag_for_run ::: "${CRAQ_RUNS[@]}"



#deactivate ragtag and activate seqkit
conda deactivate
conda activate seqkit

#perform for each output directory (asm5 and asm10)
#split a single parameter combination's scaffold fasta into chromosomes-only and unplaced, then index all three
extract_and_index() {
    local run_name="$1"
    local f_val="$2"
    local d_val="$3"
    local outdir="${RAGTAG_SCAFFOLD_DIR}/${run_name}/f${f_val}_d${d_val}"
    local prefix="SAMPLE_CLI.${run_name}.f${f_val}_d${d_val}"
    local scaffold_fasta="${outdir}/${prefix}.ragtag.scaffold.fasta"

    seqkit grep -n -r -p '_RagTag$' "${scaffold_fasta}" > "${outdir}/${prefix}.ragtag.scaffold.chromosomes.fasta"
    seqkit grep -v -n -r -p '_RagTag$' "${scaffold_fasta}" > "${outdir}/${prefix}.ragtag.scaffold.unplaced.fasta"

    for FASTA in "${outdir}"/${prefix}.*.fasta; do
        BASE=$(basename "${FASTA}" .fasta)
        seqkit fx2tab --length --name --header-line "${FASTA}" > "${outdir}/${BASE}.lengths"
    done
}

extract_and_index_for_run() {
    local run_name="$1"
    extract_and_index "${run_name}" 15000 500000 \
        1> "${RAGTAG_SCAFFOLD_DIR}/${run_name}.extract_index.stdout.log" \
        2> "${RAGTAG_SCAFFOLD_DIR}/${run_name}.extract_index.stderr.log"
}

#run extraction/indexing for every parameter combination directory
export RAGTAG_SCAFFOLD_DIR
export -f extract_and_index extract_and_index_for_run
parallel -j "${SCAFFOLD_JOBS}" --joblog "${RAGTAG_SCAFFOLD_DIR}/extract_index.joblog" \
    --halt soon,fail=1 extract_and_index_for_run ::: "${CRAQ_RUNS[@]}"

#align filtered HiFi reads to each final scaffold and write indexed CRAMs
conda deactivate
conda activate helper-tools

align_reads_to_scaffold() {
    local run_name="$1"
    local f_val="$2"
    local d_val="$3"
    local outdir="${RAGTAG_SCAFFOLD_DIR}/${run_name}/f${f_val}_d${d_val}"
    local prefix="SAMPLE_CLI.${run_name}.f${f_val}_d${d_val}"
    local scaffold_fasta="${outdir}/${prefix}.ragtag.scaffold.fasta"
    local scaffold_cram="${outdir}/${prefix}.reads.cram"

    samtools faidx "${scaffold_fasta}" || return 1
    minimap2 -ax map-hifi -t "${ALIGN_THREADS}" --secondary=no -N 1 -p 0.8 --eqx "${scaffold_fasta}" "${FILTERED_READS}" | \
        samtools view -C -T "${scaffold_fasta}" -q 30 -F 2308 -@ "${ALIGN_THREADS}" - | \
        samtools sort -@ "${ALIGN_THREADS}" -O CRAM --reference "${scaffold_fasta}" -o "${scaffold_cram}" - \
        || { echo "minimap2/samtools scaffold read alignment failed for ${scaffold_fasta}"; return 1; }

    samtools index "${scaffold_cram}" || return 1
}

align_reads_for_run() {
    local run_name="$1"
    align_reads_to_scaffold "${run_name}" 15000 500000 \
        1> "${RAGTAG_SCAFFOLD_DIR}/${run_name}.align_reads.stdout.log" \
        2> "${RAGTAG_SCAFFOLD_DIR}/${run_name}.align_reads.stderr.log"
}

export RAGTAG_SCAFFOLD_DIR FILTERED_READS ALIGN_THREADS
export -f align_reads_to_scaffold align_reads_for_run
parallel -j "${ALIGN_JOBS}" --joblog "${RAGTAG_SCAFFOLD_DIR}/align_reads.joblog" \
    --halt soon,fail=1 align_reads_for_run ::: "${CRAQ_RUNS[@]}"
} 1> "__RESULTS_DIR__/stdout.log" 2> "__RESULTS_DIR__/stderr.log"
