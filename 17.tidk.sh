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
ENDS_OUT_DIR="${OUTPUT_DIR}/ends"
SEARCH_OUT_DIR="${OUTPUT_DIR}/search"
TELOMERE_REPEAT="TTTAGGG"

#make output directory
mkdir -p "${ENDS_OUT_DIR}" "${SEARCH_OUT_DIR}"

#cd to output directory
cd "${OUTPUT_DIR}"

#run tidk explore (attempt to find the simple telomeric repeat unit in the genome provided)
tidk explore -l -m -x --log "${RAGATAG_SCAFFOLD_FASTA}" > "${OUTPUT_DIR}/SAMPLE_CLI.explore.tsv"

#run tidk ends (checks both ends of each sequence in an assembly for a telomere, and reports which sequences are telomere-to-telomere (T2T)
tidk ends --window --min-length --max-offset --min-sequence-length --string "${TELOMERE_REPEAT}" \
    -o SAMPLE_CLI -d "${ENDS_OUT_DIR}" "${RAGATAG_SCAFFOLD_FASTA}"

#run tidk search (find telomere and return counts of occurence in windows across the genome)
tidk search --string "${TELOMERE_REPEAT}" --min-length --max-offset -o SAMPLE_CLI.search -d "${SEARCH_OUT_DIR}" --log "${RAGATAG_SCAFFOLD_FASTA}"

#run tidk plot (plot the output of tidk search)
tidk plot --tsv "${SEARCH_OUT_DIR}/SAMPLE_CLI.search.tsv" --height --width --output --fontsize --strokewidth -o "${OUTPUT_DIR}/SAMPLE_CLI.search_plot.pdf"