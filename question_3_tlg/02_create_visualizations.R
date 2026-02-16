cat("==== 02_create_visualizations.R START ====\n")
cat("Timestamp:", format(Sys.time(), "%Y-%m-%d %H:%M:%S"), "\n\n")

# load packages
suppressPackageStartupMessages({
  library(dplyr)
  library(ggplot2)
  library(forcats)
  library(scales)
})

# Load ADaM datasets
adsl <- pharmaverseadam::adsl
adae <- pharmaverseadam::adae

# outputs folder
out_dir <- "question_3_tlg/outputs"
dir.create(out_dir, showWarnings = FALSE, recursive = TRUE)

## Plot 1. AE Severity distribution by treatment

# Filter safety TEAE records
adae_teae <- adae %>%
  filter(
    SAFFL == "Y",      # safety population
    TRTEMFL == "Y",    # treatment-emergent AEs
    !is.na(AESEV),
    !is.na(TRT01A)
  ) %>%
  mutate(
    AESEV = factor(toupper(AESEV),
                   levels = c("MILD", "MODERATE", "SEVERE")),
    TRT01A = factor(TRT01A)
  )

# Create stacked bar chart 
p1 <- ggplot(adae_teae, aes(x = TRT01A, fill = AESEV)) +
  geom_bar() +
  labs(
    title = "AE severity distribution by treatment",
    x = "Treatment Arm",
    y = "Count of AEs",
    fill = "Severity/Intensity"
  ) +
  theme_bw() +
  theme(
    plot.title = element_text(face = "bold"),
    legend.position = "right"
  )

# Save Plot 1 as PNG
ggsave(
  filename = file.path(out_dir, "plot1_ae_severity_by_treatment.png"),
  plot = p1,
  width = 8, height = 5, dpi = 300
)

## Plot 2. Top 10 Most Frequent AEs with 95% CI

# Define safety population denominator
adsl_saf <- adsl %>%
  filter(SAFFL == "Y")
# total safety subjects
N <- n_distinct(adsl_saf$USUBJID)  

# Count subjects with ≥1 TEAE per AETERM 
top10 <- adae %>%
  filter(
    SAFFL == "Y",
    TRTEMFL == "Y",
    !is.na(AETERM)
  ) %>%
  distinct(USUBJID, AETERM) %>%  # subject-level incidence
  count(AETERM, name = "n_subj") %>%
  mutate(p = n_subj / N) %>%
  arrange(desc(n_subj)) %>%
  slice_head(n = 10)

# Compute exact 95% CIs 
top10_ci <- top10 %>%
  rowwise() %>%
  mutate(
    ci_low = binom.test(n_subj, N)$conf.int[1],
    ci_high = binom.test(n_subj, N)$conf.int[2]
  ) %>%
  ungroup() %>%
  mutate(
    AETERM = fct_reorder(AETERM, p)  # order by incidence
  )

# Create forest-style incidence plot 
p2 <- ggplot(top10_ci, aes(x = p, y = AETERM)) +
  geom_errorbar(
    aes(xmin = ci_low, xmax = ci_high),
    orientation = "y",
    height = 0.2
  ) +
  geom_point(size = 2) +
  scale_x_continuous(labels = percent_format(accuracy = 1)) +
  labs(
    title = "Top 10 Most Frequent Adverse Events",
    subtitle = paste0("n = ", N, " subjects; 95% Clopper-Pearson CIs"),
    x = "Percentage of Patients (%)",
    y = NULL
  ) +
  theme_bw() +
  theme(
    plot.title = element_text(face = "bold"),
    axis.text.y = element_text(size = 9)
  )

#  Save Plot 2 as PNG 
ggsave(
  filename = file.path(out_dir, "plot2_top10_aeterm_incidence_ci.png"),
  plot = p2,
  width = 8, height = 5, dpi = 300
)

cat("==== create_adsl.R COMPLETED SUCCESSFULLY ====\n")
