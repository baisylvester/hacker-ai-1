import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { t } from "@/i18n";
import type { SiteReconstruction } from "@/lib/public-site-analysis";

export function PublicSiteReconstruction({ reconstruction }: { reconstruction: SiteReconstruction }) {
  const { model, plan } = reconstruction;
  return (
    <Card>
      <CardHeader>
        <CardTitle>{t("WhiteRabbitNeo reconstruction analysis")}</CardTitle>
        <p className="break-all font-mono text-muted-foreground text-xs">{model}</p>
      </CardHeader>
      <CardContent className="space-y-4 text-sm">
        <p>{plan.summary}</p>
        <p className="text-muted-foreground">
          {t(
            "AI interpretation of the collected snapshot. Review recommendations against the sources; private backend details remain unknown.",
          )}
        </p>
        {plan.pages.map((page) => (
          <div key={page.route} className="space-y-1 rounded-lg border p-3">
            <p className="break-all font-mono font-semibold">{page.route}</p>
            <p>{page.purpose}</p>
            <p className="text-muted-foreground">{page.components.join(" · ")}</p>
            <p className="font-mono text-muted-foreground text-xs">{page.evidence_ids.join(", ")}</p>
          </div>
        ))}
        <details className="rounded-lg border p-3">
          <summary className="cursor-pointer font-medium">
            {t("Design recommendations and implementation plan")}
          </summary>
          <ul className="mt-3 list-inside list-disc space-y-2">
            {plan.design_notes.map((note) => (
              <li key={note.recommendation}>
                {note.recommendation} ({note.evidence_ids.join(", ")})
              </li>
            ))}
          </ul>
          <p className="mt-4 font-medium">{t("Proposed replacement backend")}</p>
          <p className="mt-1">{plan.proposed_backend}</p>
          <ol className="mt-4 list-inside list-decimal space-y-2">
            {plan.implementation_steps.map((step) => (
              <li key={step}>{step}</li>
            ))}
          </ol>
          <ul className="mt-4 list-inside list-disc space-y-2 text-muted-foreground">
            {plan.unknowns.map((gap) => (
              <li key={gap}>{gap}</li>
            ))}
          </ul>
        </details>
      </CardContent>
    </Card>
  );
}
