#!/bin/bash
#PBS -l ncpus=80
#PBS -l mem=256GB
#PBS -q bix
#PBS -l walltime=12:00:00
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
conda activate ragtag

#resource parameters
THREADS=80

#directories and files
SCRIPTS_DIR="/new-home/25086138/masters/tomato/scripts/plant_genome_assembler"
WORKDIR="${TOMATO_PATH}/SAMPLE_CLI"
REF_DIR="${TOMATO_PATH}/data/reference_data"
REF_GENOME="/new-home/25086138/masters/tomato/03/results/07.1.agp_correct/ragtag_output/d03.ragtag.scaffold.chromosomes.fasta"
ALL_RESULTS_DIR="${WORKDIR}/results"
RAGTAG_SCAFFOLD_DIR="__RESULTS_DIR__"
HIFIASM_DIR="${ALL_RESULTS_DIR}/03.hifiasm"
P_CONTIGS_IN="${HIFIASM_DIR}/dSAMPLE_CLI_primary_renamed.fa"
FILTERED_READS="${WORKDIR}/raw_reads/filtered_reads/dSAMPLE_CLI_filtered_minlen7000.fastq.gz"
TEMP_DIR="${RAGTAG_SCAFFOLD_DIR}/${PBS_JOBID}_temp"

#make temp directory to fastas to so the original ones are accessible to other scripts
mkdir -p "${TEMP_DIR}"

#automatically remove TEMP_DIR whenever the script exits (normal or error)
trap 'rm -rf "${TEMP_DIR}"' EXIT

#copy fastas file to temporary directory
cp "${P_CONTIGS_IN}" \
    "${REF_GENOME}" "${TEMP_DIR}/"

#unzip reference fasta
# gzip -d "${TEMP_DIR}/$(basename "${REF_GENOME}")"

#reassign variables to the temp directory versions
P_CONTIGS_IN="${TEMP_DIR}/$(basename "${P_CONTIGS_IN}")"
REF_GENOME="${TEMP_DIR}/$(basename "${REF_GENOME}")"

#scaffold assemblies asm5
#run ragtag scaffold for a given (-f, -d) combination, into its own subdirectory
#run ragtag scaffold for a given (-f, -d) combination, into its own subdirectory
run_ragtag_scaffold() {
    local f_val="$1"
    local d_val="$2"
    local outdir="${RAGTAG_SCAFFOLD_DIR}/f${f_val}_d${d_val}"
    local prefix="SAMPLE_CLI.f${f_val}_d${d_val}"

    ragtag.py scaffold --remove-small -f "${f_val}" -d "${d_val}" -i 0.5 \
        -a 0.5 -s 0.5 --mm2-params '-x asm5' -t "${THREADS}" \
        -o "${outdir}" "${REF_GENOME}" "${P_CONTIGS_IN}" \
        || { echo "ragtag scaffold failed for -f ${f_val} -d ${d_val}"; exit 1; }

    #prefix all ragtag.py outputs with sample name and parameter combination
    for RAGTAG_OUT in "${outdir}"/ragtag.scaffold.*; do
        mv "${RAGTAG_OUT}" "${outdir}/${prefix}.$(basename "${RAGTAG_OUT}")"
    done
}

#parameter sweep
for f_val in 15000; do
    for d_val in 500000; do
        run_ragtag_scaffold "${f_val}" "${d_val}"
    done
done



#deactivate ragtag and activate seqkit
conda deactivate
conda activate seqkit

#perform for each output directory (asm5 and asm10)
#split a single parameter combination's scaffold fasta into chromosomes-only and unplaced, then index all three
extract_and_index() {
    local f_val="$1"
    local d_val="$2"
    local outdir="${RAGTAG_SCAFFOLD_DIR}/f${f_val}_d${d_val}"
    local prefix="SAMPLE_CLI.f${f_val}_d${d_val}"
    local scaffold_fasta="${outdir}/${prefix}.ragtag.scaffold.fasta"

    seqkit grep -n -r -p '_RagTag$' "${scaffold_fasta}" > "${outdir}/${prefix}.ragtag.scaffold.chromosomes.fasta"
    seqkit grep -v -n -r -p '_RagTag$' "${scaffold_fasta}" > "${outdir}/${prefix}.ragtag.scaffold.unplaced.fasta"

    for FASTA in "${outdir}"/${prefix}.*.fasta; do
        BASE=$(basename "${FASTA}" .fasta)
        seqkit fx2tab --length --name --header-line "${FASTA}" > "${outdir}/${BASE}.lengths"
    done
}

#run extraction/indexing for every parameter combination directory
for f_val in 15000; do
    for d_val in 500000; do
        extract_and_index "${f_val}" "${d_val}"
    done
done

# #align filtered HiFi reads to each final scaffold and write indexed CRAMs
# conda deactivate
# conda activate helper-tools

# align_reads_to_scaffold() {
#     local f_val="$1"
#     local d_val="$2"
#     local outdir="${RAGTAG_SCAFFOLD_DIR}/f${f_val}_d${d_val}"
#     local prefix="SAMPLE_CLI.f${f_val}_d${d_val}"
#     local scaffold_fasta="${outdir}/${prefix}.ragtag.scaffold.fasta"
#     local scaffold_cram="${outdir}/${prefix}.reads.cram"

#     samtools faidx "${scaffold_fasta}"
#     minimap2 -ax map-hifi -t "${THREADS}" --secondary=no -N 1 -p 0.8 --eqx "${scaffold_fasta}" "${FILTERED_READS}" | \
#         samtools view -C -T "${scaffold_fasta}" -q 30 -F 2308 -@ "${THREADS}" - | \
#         samtools sort -@ "${THREADS}" -O CRAM --reference "${scaffold_fasta}" -o "${scaffold_cram}" - \
#         || { echo "minimap2/samtools scaffold read alignment failed for ${scaffold_fasta}"; return 1; }

#     samtools index "${scaffold_cram}"
# }

# for f_val in 15000; do
#     for d_val in 500000; do
#         align_reads_to_scaffold "${f_val}" "${d_val}"
#     done
# done

#submit downstream RagTag scaffold analyses after correction completes
cd "${SCRIPTS_DIR}"
bash submit.sh 06.1.busco_ragtag.sh SAMPLE_CLI
bash submit.sh 06.2.quast_ragtag.sh SAMPLE_CLI
bash submit.sh 06.3.merqury_ragtag.sh SAMPLE_CLI