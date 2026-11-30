#PBS -l ncpus=16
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
conda activate tidk

#resource parameters
THREADS=16
WORKDIR="${TOMATO_PATH}/SAMPLE_CLI"
ALL_RESULTS_DIR="${WORKDIR}/results"
OUTPUT_DIR="__RESULTS_DIR__"
RAGATAG_SCAFFOLD_FASTA="${ALL_RESULTS_DIR}/07.1.agp_correct/ragtag_output/dSAMPLE_CLI.ragtag.scaffold.fasta"
SAMPLE_ID="SAMPLE_CLI"

#make output directory
mkdir -p "${OUTPUT_DIR}"
OUTPUT_DIR="$(cd "${OUTPUT_DIR}" && pwd)"

#cd to output directory
cd "${OUTPUT_DIR}"

#run tidk explore (attempt to find the simple telomeric repeat unit in the genome provided)
tidk explore --minimum 5 --maximum 12 --threshold 100 --distance 0.01 --log \
  "${RAGATAG_SCAFFOLD_FASTA}" > "${OUTPUT_DIR}/${SAMPLE_ID}.explore.tsv"

for TELOMERE_REPEAT in TTTAGGG TTAAGGG; do
    REPEAT_OUT_DIR="${OUTPUT_DIR}/${TELOMERE_REPEAT}"
    ENDS_OUT_DIR="${REPEAT_OUT_DIR}/ends"
    SEARCH_OUT_DIR="${REPEAT_OUT_DIR}/search"
    PLOT_OUT_DIR="${REPEAT_OUT_DIR}/plot"

    mkdir -p "${ENDS_OUT_DIR}" "${SEARCH_OUT_DIR}" "${PLOT_OUT_DIR}"

    #run tidk ends (checks both ends of each sequence in an assembly for a telomere, and reports which sequences are telomere-to-telomere (T2T)
    tidk ends --window 10000 --min-length 200 --max-offset 1000 \
        --min-sequence-length 0 --string "${TELOMERE_REPEAT}" \
        -o "${SAMPLE_ID}.${TELOMERE_REPEAT}" -d "${ENDS_OUT_DIR}" \
        "${RAGATAG_SCAFFOLD_FASTA}"

    #run tidk search (find telomere and return counts of occurence in windows across the genome)
    tidk search --string "${TELOMERE_REPEAT}" --window 10000 \
        -o "${SAMPLE_ID}.${TELOMERE_REPEAT}.search" -d "${SEARCH_OUT_DIR}" --log \
        "${RAGATAG_SCAFFOLD_FASTA}"

    #run tidk plot (plot the output of tidk search)
    tidk plot \
        --tsv "${SEARCH_OUT_DIR}/${SAMPLE_ID}.${TELOMERE_REPEAT}.search_telomeric_repeat_windows.tsv" \
        --height 200 --width 1000 --fontsize 12 --strokewidth 2 \
        --output "${PLOT_OUT_DIR}/${SAMPLE_ID}.${TELOMERE_REPEAT}.search_plot"
done