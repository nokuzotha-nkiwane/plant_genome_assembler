#!/bin/bash
#PBS -l ncpus=108
#PBS -l mem=300GB
#PBS -q bix
#PBS -l walltime=4:00:00
#PBS -N SAMPLE_CLI_STEP_PBS
#PBS -o OUTPUT_FILE_PBS
#PBS -e ERROR_FILE_PBS
#PBS -m be
#PBS -M PBS_EMAIL

# kill execution at first error
set -euxo pipefail 

# for evaluating variables in ~/.pbsrc
source ~/.pbsrc

#load modules
module load app/miniconda/mamba
conda activate seqkit
module load app/parallel/parallel

#resources
THREADS=36

#read length threshold used for the ragtag/busco inputs
MINLEN=8000
PREFIX="SAMPLE_CLI.minlen${MINLEN}.f15000_d500000"

# directories and files
WORKDIR="${TOMATO_PATH}/SAMPLE_CLI"
REF_GENOME="/new-home/25086138/masters/tomato/03/results/07.1.agp_correct/ragtag_output/d03.ragtag.scaffold.chromosomes.fasta"
ALL_RESULTS_DIR="${WORKDIR}/results"
UNPLACED_SCAFFOLDS_FASTA="${ALL_RESULTS_DIR}/05.2.ragtag_scaffold/f15000_d500000/SAMPLE_CLI.f15000_d500000.ragtag.scaffold.unplaced.fasta"
SCAFFOLD_FASTA="${ALL_RESULTS_DIR}/05.2.ragtag_scaffold/f15000_d500000/SAMPLE_CLI.f15000_d500000.ragtag.scaffold.chromosomes.fasta"
FULL_SCAFFOLD_FASTA="${ALL_RESULTS_DIR}/05.2.ragtag_scaffold/f15000_d500000/SAMPLE_CLI.f15000_d500000.ragtag.scaffold.fasta"
BUSCO_DIR="${ALL_RESULTS_DIR}/06.1.busco_ragtag"
BUSCO_MISSING_CHRSM_SCAFFOLDS="${BUSCO_DIR}/SAMPLE_CLI.f15000_d500000.ragtag.scaffold.chromosomes_busco/run_solanales_odb10/missing_busco_list.tsv"
BUSCO_FULL_UNPLACED_SCAFFOLDS="${BUSCO_DIR}/SAMPLE_CLI.f15000_d500000.ragtag.scaffold.unplaced_busco/run_solanales_odb10/full_table.tsv"
OUTPUT_DIR="__RESULTS_DIR__"
CMPLTE_FROM_UNPLACED_LIST="${OUTPUT_DIR}/complete_from_full_unplaced.list"
CONSOLIDATED_MISSINGS_LIST="${OUTPUT_DIR}/consoldated_missings.contigs.list"
unique_CONSOLIDATED_MISSINGS_LIST="${OUTPUT_DIR}/unique_consoldated_missings.contigs.list"
unique_CONSOLIDATED_MISSINGS_FASTA="${OUTPUT_DIR}/unique_consoldated_missings.fasta"
DGENIES_INPUT="${OUTPUT_DIR}/dgenies_input"
SORTED_BAM="${OUTPUT_DIR}/dSAMPLE_CLI_aln5.sorted.bam"
PAF_OUT="${OUTPUT_DIR}/dSAMPLE_CLI_aln5.paf"
SCAFFOLD_PAF_OUT="${OUTPUT_DIR}/dSAMPLE_CLI_to_scaffold_aln5.paf"
RAW_READS="${WORKDIR}/raw_reads/filtered_reads/dSAMPLE_CLI_filtered_minlen7000.fastq.gz"
FULL_SCAFFOLD_READS_BAM="${OUTPUT_DIR}/dSAMPLE_CLI_full_scaffold_reads.bam"
AGP="${ALL_RESULTS_DIR}/05.2.ragtag_scaffold/f15000_d500000"

# make dgenies input directory
mkdir -p "${DGENIES_INPUT}"

#copy the ragtag agp that may need to be corrected
cp ${AGP}/*.scaffold.agp "${OUTPUT_DIR}/ragtag.scaffold_to_correct.agp"

# read full_table.tsv (BUSCO_FULL_UNPLACED_SCAFFOLDS) of unplaced scaffolds from line 4
#from col2 grep 'Complete' and print the whole line to CMPLTE_FROM_UNPLACED_LIST
grep -v '^#' "${BUSCO_FULL_UNPLACED_SCAFFOLDS}" | awk -F'\t' '$2=="Complete"' > "${CMPLTE_FROM_UNPLACED_LIST}" \
    || { echo "Failed to parse ${BUSCO_FULL_UNPLACED_SCAFFOLDS}"; exit 1; }

# read missing_busco_list.tsv (BUSCO_MISSING_CHRSM_SCAFFOLDS) of unplaced scaffolds from line 4
grep -v '^#' "${BUSCO_MISSING_CHRSM_SCAFFOLDS}" | awk -F'\t' '{print $1}' > "${OUTPUT_DIR}/missing_ids.list"

# read each line of list (single column list) and check if found in CMPLTE_FROM_UNPLACED_LIST
# if found print entire line to CONSOLIDATED_MISSINGS_LIST
awk -F'\t' 'NR==FNR {missing[$1]; next} $1 in missing' "${OUTPUT_DIR}/missing_ids.list" "${CMPLTE_FROM_UNPLACED_LIST}" > "${CONSOLIDATED_MISSINGS_LIST}" \
    || { echo "Failed to cross-reference BUSCO tables"; exit 1; }

# in CONSOLIDATED_MISSINGS_LIST print third column with contig/sequence name to a list (unique_CONSOLIDATED_MISSINGS_LIST)
#sort and deduplicate list
awk -F'\t' '{print $3}' "${CONSOLIDATED_MISSINGS_LIST}" | sort -u > "${unique_CONSOLIDATED_MISSINGS_LIST}"

#if file empty emit a warning instead of silent failure
if [[ ! -s "${unique_CONSOLIDATED_MISSINGS_LIST}" ]]; then
    echo "No BUSCOs missing-in-chromosomes-but-complete-in-unplaced found — nothing to extract."
fi

#use the sorted list to extract the sequences from the orignal fasta (UNPLACED_SCAFFOLDS_FASTA) and print the matches to a
#new fasta unique_CONSOLIDATED_MISSINGS_FASTA
seqkit grep -f "${unique_CONSOLIDATED_MISSINGS_LIST}" "${UNPLACED_SCAFFOLDS_FASTA}" > "${unique_CONSOLIDATED_MISSINGS_FASTA}" \
    || { echo "seqkit grep failed"; exit 1; }

#deactivate seqkit environment and activate minimap2
conda deactivate
conda activate helper-tools

#run the three independent alignments concurrently; the PBS allocation provides 36 CPUs per job
minimap2 -cx asm5 --cs -t "${THREADS}" "${REF_GENOME}" "${unique_CONSOLIDATED_MISSINGS_FASTA}" > "${PAF_OUT}" &
PAF_PID=$!

minimap2 -cx asm5 --cs -t "${THREADS}" "${SCAFFOLD_FASTA}" "${unique_CONSOLIDATED_MISSINGS_FASTA}" > "${SCAFFOLD_PAF_OUT}" &
SCAFFOLD_PAF_PID=$!

#samtools sort uses two worker threads plus its main thread alongside 33 minimap2 threads
minimap2 -ax asm5 -t 33 "${REF_GENOME}" "${unique_CONSOLIDATED_MISSINGS_FASTA}" | samtools sort -@ 2 -o "${SORTED_BAM}" - &
BAM_PID=$!

ALIGNMENT_STATUS=0
if ! wait "${PAF_PID}"; then
    echo "minimap2 PAF generation failed"
    ALIGNMENT_STATUS=1
fi
if ! wait "${SCAFFOLD_PAF_PID}"; then
    echo "minimap2 scaffold PAF generation failed"
    ALIGNMENT_STATUS=1
fi
if ! wait "${BAM_PID}"; then
    echo "minimap2/samtools sort failed"
    ALIGNMENT_STATUS=1
fi
if (( ALIGNMENT_STATUS != 0 )); then
    exit 1
fi

samtools index "${SORTED_BAM}"


# #align raw reads to the full RagTag scaffold output for visualisation
# minimap2 -ax map-hifi -t "${THREADS}" --secondary=no -N 1 -p 0.8 --eqx "${FULL_SCAFFOLD_FASTA}" "${RAW_READS}" | \
#     samtools view -b -q 30 -F 2308 -@ "${THREADS}" - | \
#     samtools sort -@ "${THREADS}" -o "${FULL_SCAFFOLD_READS_BAM}" - \
#     || { echo "minimap2/samtools full scaffold read alignment failed"; exit 1; }
# samtools index "${FULL_SCAFFOLD_READS_BAM}"

#copy PAF outputs and symlink the FASTA inputs into DGENIES_INPUT
cp "${PAF_OUT}" "${SCAFFOLD_PAF_OUT}" "${DGENIES_INPUT}/"
ln -s "${unique_CONSOLIDATED_MISSINGS_FASTA}" "${DGENIES_INPUT}/"
ln -s "${REF_GENOME}" "${DGENIES_INPUT}/"
ln -s "${SCAFFOLD_FASTA}" "${DGENIES_INPUT}/"
ln -s "${FULL_SCAFFOLD_FASTA}" "${DGENIES_INPUT}/"
# ln -s "${FULL_SCAFFOLD_READS_BAM}" "${DGENIES_INPUT}/"
# ln -s "${FULL_SCAFFOLD_READS_BAM}.bai" "${DGENIES_INPUT}/"