#!/bin/bash
#PBS -l select=1:ncpus=72:mem=256GB
#PBS -q bix
#PBS -l walltime=24:00:00
#PBS -N SAMPLE_CLI_STEP_PBS
#PBS -o OUTPUT_FILE_PBS
#PBS -e ERROR_FILE_PBS
#PBS -m be
#PBS -M PBS_EMAIL

{
# kill execution at first error
set -euxo pipefail 

# for evaluating variables in ~/.pbsrc
source ~/.pbsrc

#load modules
module load app/miniconda/mamba
conda activate seqkit

#resources
THREADS=36
JOBS=2

#read length threshold used for the ragtag/busco inputs
MINLEN=8000
PREFIX="SAMPLE_CLI.minlen${MINLEN}.f15000_d500000"

# directories and files
WORKDIR="${TOMATO_PATH}/SAMPLE_CLI"
REF_GENOME="${TOMATO_PATH}/data/reference_data/SL5.0.fasta.gz"
ALL_RESULTS_DIR="${WORKDIR}/results"
BUSCO_DIR="${ALL_RESULTS_DIR}/06.1.busco_ragtag"
OUTPUT_DIR="__RESULTS_DIR__"
RAW_READS="${WORKDIR}/raw_reads/filtered_reads/dSAMPLE_CLI_filtered_minlen7000.fastq.gz"
CRAQ_RUNS=(default ln_1 lf_0.65 q_30 all_changes)

run_analysis() {
    local RUN_NAME="$1"
    local RAGTAG_OUTPUT_DIR="${ALL_RESULTS_DIR}/05.2.ragtag_scaffold/${RUN_NAME}/f15000_d500000"
    local PREFIX="SAMPLE_CLI.${RUN_NAME}.f15000_d500000"
    local UNPLACED_SCAFFOLDS_FASTA="${RAGTAG_OUTPUT_DIR}/${PREFIX}.ragtag.scaffold.unplaced.fasta"
    local SCAFFOLD_FASTA="${RAGTAG_OUTPUT_DIR}/${PREFIX}.ragtag.scaffold.chromosomes.fasta"
    local FULL_SCAFFOLD_FASTA="${RAGTAG_OUTPUT_DIR}/${PREFIX}.ragtag.scaffold.fasta"
    local CHROMOSOME_BUSCO_DIR="${PREFIX}.ragtag.scaffold.chromosomes_busco/run_solanales_odb10"
    local UNPLACED_BUSCO_DIR="${PREFIX}.ragtag.scaffold.unplaced_busco/run_solanales_odb10"
    local BUSCO_MISSING_CHRSM_SCAFFOLDS=""
    local BUSCO_FULL_UNPLACED_SCAFFOLDS=""
    local BUSCO_ROOT
    local BUSCO_LAYOUT
    local CANDIDATE_BUSCO_DIR
    local CANDIDATE_MISSING_TABLE
    local CANDIDATE_FULL_TABLE
    local BUSCO_ROOTS=("${BUSCO_DIR}")

    for BUSCO_ROOT in "${BUSCO_ROOTS[@]}"; do
        for BUSCO_LAYOUT in per-run flat; do
            if [[ "${BUSCO_LAYOUT}" == per-run ]]; then
                CANDIDATE_BUSCO_DIR="${BUSCO_ROOT}/${RUN_NAME}"
            else
                CANDIDATE_BUSCO_DIR="${BUSCO_ROOT}"
            fi
            CANDIDATE_MISSING_TABLE="${CANDIDATE_BUSCO_DIR}/${CHROMOSOME_BUSCO_DIR}/missing_busco_list.tsv"
            CANDIDATE_FULL_TABLE="${CANDIDATE_BUSCO_DIR}/${UNPLACED_BUSCO_DIR}/full_table.tsv"
            if [[ -s "${CANDIDATE_MISSING_TABLE}" && -s "${CANDIDATE_FULL_TABLE}" ]]; then
                BUSCO_MISSING_CHRSM_SCAFFOLDS="${CANDIDATE_MISSING_TABLE}"
                BUSCO_FULL_UNPLACED_SCAFFOLDS="${CANDIDATE_FULL_TABLE}"
                break 2
            fi
        done
    done

    if [[ -z "${BUSCO_MISSING_CHRSM_SCAFFOLDS}" || -z "${BUSCO_FULL_UNPLACED_SCAFFOLDS}" ]]; then
        echo "BUSCO tables for ${RUN_NAME} not found in per-run or flat output under ${BUSCO_DIR}"
        return 1
    fi
    local RUN_OUTPUT_DIR="${OUTPUT_DIR}/${RUN_NAME}"
    local CMPLTE_FROM_UNPLACED_LIST="${RUN_OUTPUT_DIR}/complete_from_full_unplaced.list"
    local CONSOLIDATED_MISSINGS_LIST="${RUN_OUTPUT_DIR}/consoldated_missings.contigs.list"
    local unique_CONSOLIDATED_MISSINGS_LIST="${RUN_OUTPUT_DIR}/unique_consoldated_missings.contigs.list"
    local unique_CONSOLIDATED_MISSINGS_FASTA="${RUN_OUTPUT_DIR}/unique_consoldated_missings.fasta"
    local DGENIES_INPUT="${RUN_OUTPUT_DIR}/dgenies_input"
    local SORTED_BAM="${RUN_OUTPUT_DIR}/dSAMPLE_CLI_aln5.sorted.bam"
    local PAF_OUT="${RUN_OUTPUT_DIR}/dSAMPLE_CLI_aln5.paf"
    local SCAFFOLD_PAF_OUT="${RUN_OUTPUT_DIR}/dSAMPLE_CLI_to_scaffold_aln5.paf"
    local FULL_SCAFFOLD_READS_BAM="${RUN_OUTPUT_DIR}/dSAMPLE_CLI_full_scaffold_reads.bam"
    local AGP="${RAGTAG_OUTPUT_DIR}"

    mkdir -p "${DGENIES_INPUT}"
    cp "${AGP}"/*.scaffold.agp "${RUN_OUTPUT_DIR}/ragtag.scaffold_to_correct.agp"

    grep -v '^#' "${BUSCO_FULL_UNPLACED_SCAFFOLDS}" | awk -F'\t' '$2=="Complete"' > "${CMPLTE_FROM_UNPLACED_LIST}" \
        || { echo "Failed to parse ${BUSCO_FULL_UNPLACED_SCAFFOLDS}"; exit 1; }
    grep -v '^#' "${BUSCO_MISSING_CHRSM_SCAFFOLDS}" | awk -F'\t' '{print $1}' > "${RUN_OUTPUT_DIR}/missing_ids.list"
    awk -F'\t' 'NR==FNR {missing[$1]; next} $1 in missing' "${RUN_OUTPUT_DIR}/missing_ids.list" "${CMPLTE_FROM_UNPLACED_LIST}" > "${CONSOLIDATED_MISSINGS_LIST}" \
        || { echo "Failed to cross-reference BUSCO tables"; exit 1; }
    awk -F'\t' '{print $3}' "${CONSOLIDATED_MISSINGS_LIST}" | sort -u > "${unique_CONSOLIDATED_MISSINGS_LIST}"

    if [[ ! -s "${unique_CONSOLIDATED_MISSINGS_LIST}" ]]; then
        echo "No BUSCOs missing-in-chromosomes-but-complete-in-unplaced found for ${RUN_NAME} — nothing to extract."
    fi

    seqkit grep -f "${unique_CONSOLIDATED_MISSINGS_LIST}" "${UNPLACED_SCAFFOLDS_FASTA}" > "${unique_CONSOLIDATED_MISSINGS_FASTA}" \
        || { echo "seqkit grep failed for ${RUN_NAME}"; exit 1; }

    conda deactivate
    conda activate helper-tools

    minimap2 -cx asm5 --cs -t "${THREADS}" "${REF_GENOME}" "${unique_CONSOLIDATED_MISSINGS_FASTA}" > "${PAF_OUT}" \
        || { echo "minimap2 PAF generation failed for ${RUN_NAME}"; exit 1; }
    minimap2 -cx asm5 --cs -t "${THREADS}" "${SCAFFOLD_FASTA}" "${unique_CONSOLIDATED_MISSINGS_FASTA}" > "${SCAFFOLD_PAF_OUT}" \
        || { echo "minimap2 scaffold PAF generation failed for ${RUN_NAME}"; exit 1; }
    minimap2 -ax asm5 -t "${THREADS}" "${REF_GENOME}" "${unique_CONSOLIDATED_MISSINGS_FASTA}" | samtools sort -@ "${THREADS}" -o "${SORTED_BAM}" - \
        || { echo "minimap2/samtools sort failed for ${RUN_NAME}"; exit 1; }
    samtools index "${SORTED_BAM}"

    minimap2 -ax map-hifi -t "${THREADS}" --secondary=no -N 1 -p 0.8 --eqx "${FULL_SCAFFOLD_FASTA}" "${RAW_READS}" | \
        samtools view -b -q 30 -F 2308 -@ "${THREADS}" - | \
        samtools sort -@ "${THREADS}" -o "${FULL_SCAFFOLD_READS_BAM}" - \
        || { echo "minimap2/samtools full scaffold read alignment failed for ${RUN_NAME}"; exit 1; }
    samtools index "${FULL_SCAFFOLD_READS_BAM}"

    cp "${PAF_OUT}" "${SCAFFOLD_PAF_OUT}" "${DGENIES_INPUT}/"
    ln -s "${unique_CONSOLIDATED_MISSINGS_FASTA}" "${DGENIES_INPUT}/"
    ln -s "${REF_GENOME}" "${DGENIES_INPUT}/"
    ln -s "${SCAFFOLD_FASTA}" "${DGENIES_INPUT}/"
    ln -s "${FULL_SCAFFOLD_FASTA}" "${DGENIES_INPUT}/"
    ln -s "${FULL_SCAFFOLD_READS_BAM}" "${DGENIES_INPUT}/"
    ln -s "${FULL_SCAFFOLD_READS_BAM}.bai" "${DGENIES_INPUT}/"
}

wait_for_batch() {
    local failed=0
    local pid
    for pid in "$@"; do
        if ! wait "${pid}"; then
            failed=1
        fi
    done
    return "${failed}"
}

PIDS=()
for RUN_NAME in "${CRAQ_RUNS[@]}"; do
    mkdir -p "${OUTPUT_DIR}/${RUN_NAME}"
    run_analysis "${RUN_NAME}" \
        1> "${OUTPUT_DIR}/${RUN_NAME}/${RUN_NAME}.stdout.log" \
        2> "${OUTPUT_DIR}/${RUN_NAME}/${RUN_NAME}.stderr.log" &
    PIDS+=("$!")
    if ((${#PIDS[@]} >= JOBS)); then
        wait_for_batch "${PIDS[@]}" || exit 1
        PIDS=()
    fi
done

if ((${#PIDS[@]})); then
    wait_for_batch "${PIDS[@]}"
fi
} 1> "__RESULTS_DIR__/stdout.log" 2> "__RESULTS_DIR__/stderr.log"