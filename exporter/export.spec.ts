/*
 * PrivacyDeck catalog exporter.
 * Compiles the macOS collection with privacy.sexy's own compiler and writes a
 * flat JSON catalog for the native Mac GUI. Run via PrivacyDeck/exporter/export.sh.
 */
import { writeFileSync } from 'node:fs';
import { it } from 'vitest';
import { loadApplicationComposite } from '@/application/Application/Loader/CompositeApplicationLoader';
import { OperatingSystem } from '@/domain/OperatingSystem';
import { RecommendationLevel } from '@/domain/Executables/Script/RecommendationLevel';
import type { Category } from '@/domain/Executables/Category/Category';
import type { Script } from '@/domain/Executables/Script/Script';

interface ExportedScript {
  id: string;
  name: string;
  level: 'standard' | 'strict' | null;
  docs: string[];
  code: string;
  revertCode: string | null;
}

interface ExportedCategory {
  id: string;
  name: string;
  docs: string[];
  categories: ExportedCategory[];
  scripts: ExportedScript[];
}

function exportScript(script: Script): ExportedScript {
  let level: ExportedScript['level'] = null;
  if (script.level === RecommendationLevel.Standard) level = 'standard';
  if (script.level === RecommendationLevel.Strict) level = 'strict';
  return {
    id: script.executableId,
    name: script.name,
    level,
    docs: [...script.docs],
    code: script.code.execute,
    revertCode: script.code.revert ?? null,
  };
}

function exportCategory(category: Category): ExportedCategory {
  return {
    id: category.executableId,
    name: category.name,
    docs: [...category.docs],
    categories: category.subcategories.map(exportCategory),
    scripts: category.scripts.map(exportScript),
  };
}

it('exports macOS catalog', () => {
  const out = process.env.PRIVACYDECK_OUT;
  if (!out) throw new Error('PRIVACYDECK_OUT not set');
  const app = loadApplicationComposite();
  const collection = app.getCollection(OperatingSystem.macOS);
  const catalog = {
    source: 'privacy.sexy',
    version: app.projectDetails.version.toString(),
    exportedAt: new Date().toISOString(),
    startCode: collection.scriptMetadata.startCode,
    endCode: collection.scriptMetadata.endCode,
    totalScripts: collection.totalScripts,
    categories: collection.actions.map(exportCategory),
  };
  writeFileSync(out, JSON.stringify(catalog, null, 1));
}, 600_000);
