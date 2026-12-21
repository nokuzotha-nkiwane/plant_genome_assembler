#!/bin/bash
#PBS -l ncpus=80
#PBS -l mem=256GB
#PBS -q bix
#PBS -l walltime=8:00:00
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

#resource allocation
THREADS=78

#read length threshold used for the ragtag/busco inputs
MINLEN=8000

# directories and files
WORKDIR="${TOMATO_PATH}/SAMPLE_CLI"
REF_DIR="${TOMATO_PATH}/data/reference_data"
REF_GENOME="${REF_DIR}/SL5.0.unplaced_removed.fasta.gz"
ALL_RESULTS_DIR="${WORKDIR}/results"
RAGTAG_SCAFFOLD_DIR="__RESULTS_DIR__"
INPUT_FASTA="${ALL_RESULTS_DIR}/05.1.1.craq/output/default/runAQI_out/out_correct.fa"
AGP="${ALL_RESULTS_DIR}/06.5.relate_missing_buscos/ragtag.scaffold_corrected.agp"
AGP2FASTA_DIR="${RAGTAG_SCAFFOLD_DIR}/agp2fasta"
RENAMED_AGP="${AGP2FASTA_DIR}/corrected.agp"
OUTPUT_FASTA="${AGP2FASTA_DIR}/corrected.fasta"
SKIP_TXT="${AGP2FASTA_DIR}/scaffold_skip.txt"
RAGTAG_OUTPUT_DIR="${RAGTAG_SCAFFOLD_DIR}/ragtag_output"
RAW_READS="${WORKDIR}/raw_reads/filtered_reads/dSAMPLE_CLI_filtered_minlen7000.fastq.gz"
FULL_SCAFFOLD_FASTA="${RAGTAG_OUTPUT_DIR}/dSAMPLE_CLI.ragtag.scaffold.fasta"
FULL_SCAFFOLD_READS_CRAM="${RAGTAG_SCAFFOLD_DIR}/dSAMPLE_CLI_full_scaffold_reads.cram"
MINIMAP_PAF="${RAGTAG_OUTPUT_DIR}/dSAMPLE_CLI_to_ref_aln5.paf"
MINIMAP_PAF_2="${RAGTAG_OUTPUT_DIR}/dSAMPLE_CLI_w-unplaced_to_ref_aln5.paf"
MINIMAP_PAF_3="${RAGTAG_OUTPUT_DIR}/ref_to_dSAMPLE_CLI_aln5.paf"
DGENIES_INPUT="${RAGTAG_SCAFFOLD_DIR}/dgenies_input"

#make dgenies input directory
mkdir -p "${DGENIES_INPUT}" "${AGP2FASTA_DIR}"

#check format of agp
ragtag.py agpcheck "${AGP}" > "${AGP2FASTA_DIR}/agpcheck.txt"

#convert the single renamed AGP to fasta
ragtag.py agp2fa "${AGP}" "${INPUT_FASTA}" > "${OUTPUT_FASTA}"

#leave AGP objects without _RagTag in column 1 unplaced during scaffolding
awk -F '\t' '!/^#/ && NF > 0 && $1 !~ /_RagTag/ {print $1}' "${AGP}" | sort -u > "${SKIP_TXT}"

#run ragtag scaffold for new fasta
ragtag.py scaffold -j "${SKIP_TXT}" --remove-small -f 15000 -d 500000 -i 0.4 -a 0.4 -s 0.4 --mm2-params '-x asm5' -t "${THREADS}" -C \
    -o "${RAGTAG_OUTPUT_DIR}" "${REF_GENOME}" "${OUTPUT_FASTA}" || { echo "ragtag scaffold failed for sample dSAMPLE_CLI"; exit 1; }

#rename the output fasta and agp to make it easier to differentiate the two samples when used together
mv "${RAGTAG_OUTPUT_DIR}/ragtag.scaffold.fasta" "${RAGTAG_OUTPUT_DIR}/dSAMPLE_CLI.ragtag.scaffold.fasta"
mv "${RAGTAG_OUTPUT_DIR}/ragtag.scaffold.agp" "${RAGTAG_OUTPUT_DIR}/dSAMPLE_CLI.ragtag.scaffold.agp"
mv "${RAGTAG_OUTPUT_DIR}/ragtag.scaffold.asm.paf" "${RAGTAG_OUTPUT_DIR}/dSAMPLE_CLI.ragtag.scaffold.asm.paf"

#rename scaffold IDs while preserving FASTA descriptions and AGP component IDs
sed -E 's/^>Chr0_RagTag([[:space:]]|$)/>Chromosome_0\1/; s/^>([0-9]+)_RagTag([[:space:]]|$)/>Chromosome_\1\2/' \
    "${FULL_SCAFFOLD_FASTA}" > "${FULL_SCAFFOLD_FASTA}.tmp"
mv "${FULL_SCAFFOLD_FASTA}.tmp" "${FULL_SCAFFOLD_FASTA}"
awk 'BEGIN {FS=OFS="\t"} !/^#/ && $1 == "Chr0_RagTag" {$1="Chromosome_0"} !/^#/ && $1 ~ /^[0-9]+_RagTag$/ {sub(/_RagTag$/, "", $1); $1="Chromosome_" $1} {print}' \
    "${RAGTAG_OUTPUT_DIR}/dSAMPLE_CLI.ragtag.scaffold.agp" > "${RAGTAG_OUTPUT_DIR}/dSAMPLE_CLI.ragtag.scaffold.agp.tmp"
mv "${RAGTAG_OUTPUT_DIR}/dSAMPLE_CLI.ragtag.scaffold.agp.tmp" "${RAGTAG_OUTPUT_DIR}/dSAMPLE_CLI.ragtag.scaffold.agp"
awk 'BEGIN {FS=OFS="\t"} function rename_id(name) {if (name == "Chr0_RagTag") return "Chromosome_0"; if (name ~ /^[0-9]+_RagTag$/) {sub(/_RagTag$/, "", name); return "Chromosome_" name} return name} {$1=rename_id($1); $6=rename_id($6); print}' \
    "${RAGTAG_OUTPUT_DIR}/dSAMPLE_CLI.ragtag.scaffold.asm.paf" > "${RAGTAG_OUTPUT_DIR}/dSAMPLE_CLI.ragtag.scaffold.asm.paf.tmp"
mv "${RAGTAG_OUTPUT_DIR}/dSAMPLE_CLI.ragtag.scaffold.asm.paf.tmp" "${RAGTAG_OUTPUT_DIR}/dSAMPLE_CLI.ragtag.scaffold.asm.paf"

#deactivate env and activate minimap 2
conda deactivate
conda activate seqkit

seqkit grep -v -n -r -p 'Chromosome_0$' "${RAGTAG_OUTPUT_DIR}/dSAMPLE_CLI.ragtag.scaffold.fasta" > "${RAGTAG_OUTPUT_DIR}/dSAMPLE_CLI.ragtag.scaffold.chromosomes.fasta"
seqkit grep -n -r -p 'Chromosome_0$' "${RAGTAG_OUTPUT_DIR}/dSAMPLE_CLI.ragtag.scaffold.fasta" > "${RAGTAG_OUTPUT_DIR}/dSAMPLE_CLI.ragtag.scaffold.unplaced.fasta"

seqkit fx2tab --length --name --header-line "${RAGTAG_OUTPUT_DIR}/dSAMPLE_CLI.ragtag.scaffold.chromosomes.fasta" \
    > "${RAGTAG_OUTPUT_DIR}/dSAMPLE_CLI.ragtag.scaffold.chromosomes.lengths"

#deactivate env and activate minimap 2
conda deactivate
conda activate helper-tools

#run minimap2 alignment
minimap2 -cx asm5 -t "${THREADS}" --eqx "${REF_GENOME}" "${RAGTAG_OUTPUT_DIR}/dSAMPLE_CLI.ragtag.scaffold.chromosomes.fasta" > "${MINIMAP_PAF}"
minimap2 -cx asm5 -t "${THREADS}" --eqx "${REF_GENOME}" "${FULL_SCAFFOLD_FASTA}" > "${MINIMAP_PAF_2}"
minimap2 -cx asm5 -t "${THREADS}" --eqx "${RAGTAG_OUTPUT_DIR}/dSAMPLE_CLI.ragtag.scaffold.chromosomes.fasta" "${REF_GENOME}"> "${MINIMAP_PAF_3}"

#align reads to the full scaffolded assembly
samtools faidx "${FULL_SCAFFOLD_FASTA}"
minimap2 -ax map-hifi -t "${THREADS}" --secondary=no -N 1 -p 0.8 --eqx "${FULL_SCAFFOLD_FASTA}" "${RAW_READS}" | \
    samtools view -C -T "${FULL_SCAFFOLD_FASTA}" -q 30 -F 2308 -@ "${THREADS}" - | \
    samtools sort -@ "${THREADS}" -O CRAM --reference "${FULL_SCAFFOLD_FASTA}" -o "${FULL_SCAFFOLD_READS_CRAM}" - \
    || { echo "minimap2/samtools full scaffold read alignment failed"; exit 1; }
samtools index "${FULL_SCAFFOLD_READS_CRAM}"

#gzip the output fasta
gzip -k "${RAGTAG_OUTPUT_DIR}/dSAMPLE_CLI.ragtag.scaffold.chromosomes.fasta"
gzip -k "${RAGTAG_OUTPUT_DIR}/dSAMPLE_CLI.ragtag.scaffold.fasta"

#move outputs to dgenies folder
mv "${RAGTAG_OUTPUT_DIR}/dSAMPLE_CLI.ragtag.scaffold.fasta.gz" "${RAGTAG_OUTPUT_DIR}/dSAMPLE_CLI.ragtag.scaffold.chromosomes.fasta.gz" "${MINIMAP_PAF}" "${MINIMAP_PAF_2}" "${MINIMAP_PAF_3}" "${DGENIES_INPUT}/"
ln -s "${FULL_SCAFFOLD_READS_CRAM}" "${DGENIES_INPUT}/"
ln -s "${FULL_SCAFFOLD_READS_CRAM}.crai" "${DGENIES_INPUT}/"
ln -s "${REF_GENOME}" "${DGENIES_INPUT}/"