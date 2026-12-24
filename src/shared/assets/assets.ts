import { z } from 'zod'

export const assetPermissionCodes = [
  'shared.asset_types.read.all_tenant',
  'shared.asset_types.lookup.all_tenant',
  'shared.asset_types.create.all_tenant',
  'shared.asset_types.update.all_tenant',
  'shared.asset_types.inactivate.all_tenant',
  'shared.asset_types.reactivate.all_tenant',
  'shared.assets.read.all_tenant',
  'shared.assets.lookup.all_tenant',
  'shared.assets.create.all_tenant',
  'shared.assets.update.all_tenant',
  'shared.assets.move.all_tenant',
  'shared.assets.inactivate.all_tenant',
  'shared.assets.reactivate.all_tenant',
  'shared.assets.decommission.all_tenant',
] as const

export const assetRegistrationStatusSchema = z.enum([
  'ACTIVE',
  'INACTIVE',
  'DECOMMISSIONED',
])

export const assetOperationalConditionSchema = z.enum([
  'OPERATIONAL',
  'PARTIAL',
  'UNDER_MAINTENANCE',
  'OUT_OF_OPERATION',
])

export const assetSpecificationFieldTypeSchema = z.enum([
  'STRING',
  'INTEGER',
  'DECIMAL',
  'BOOLEAN',
  'DATE',
  'ENUM',
])

export const assetSpecificationPatternSchema = z.enum([
  'ASSET_IDENTIFIER',
  'UPPER_ASSET_IDENTIFIER',
  'DIGITS_ONLY',
])

export type AssetSpecificationPattern = z.infer<
  typeof assetSpecificationPatternSchema
>

export const assetSpecificationPatternRegexes: Readonly<
  Record<AssetSpecificationPattern, RegExp>
> = {
  ASSET_IDENTIFIER: /^[A-Za-z0-9._/-]+$/,
  UPPER_ASSET_IDENTIFIER: /^[A-Z0-9._/-]+$/,
  DIGITS_ONLY: /^[0-9]+$/,
}

const uuidSchema = z.string().uuid()
const specificationKeySchema = z
  .string()
  .min(1)
  .max(64)
  .regex(/^[A-Za-z][A-Za-z0-9_]*$/)

export const assetSpecificationFieldSchema = z
  .object({
    key: specificationKeySchema,
    label: z.string().trim().min(1).max(160),
    type: assetSpecificationFieldTypeSchema,
    required: z.boolean(),
    nullable: z.boolean(),
    min_length: z.number().int().nonnegative().optional(),
    max_length: z.number().int().nonnegative().optional(),
    pattern: assetSpecificationPatternSchema.optional(),
    minimum: z.number().finite().optional(),
    maximum: z.number().finite().optional(),
    options: z.array(z.string().trim().min(1).max(160)).min(1).optional(),
  })
  .strict()
  .superRefine((field, context) => {
    const hasStringConstraint =
      field.min_length !== undefined ||
      field.max_length !== undefined ||
      field.pattern !== undefined
    const hasNumberConstraint =
      field.minimum !== undefined || field.maximum !== undefined

    if (field.type !== 'STRING' && hasStringConstraint) {
      context.addIssue({
        code: 'custom',
        message: 'String constraints require a STRING field.',
      })
    }
    if (!['INTEGER', 'DECIMAL'].includes(field.type) && hasNumberConstraint) {
      context.addIssue({
        code: 'custom',
        message: 'Numeric constraints require an INTEGER or DECIMAL field.',
      })
    }
    if (field.type !== 'ENUM' && field.options !== undefined) {
      context.addIssue({
        code: 'custom',
        message: 'Options require an ENUM field.',
      })
    }
    if (field.type === 'ENUM' && field.options === undefined) {
      context.addIssue({ code: 'custom', message: 'ENUM fields require options.' })
    }
    if (
      field.options !== undefined &&
      new Set(field.options).size !== field.options.length
    ) {
      context.addIssue({ code: 'custom', message: 'ENUM options must be unique.' })
    }
    if (
      field.min_length !== undefined &&
      field.max_length !== undefined &&
      field.min_length > field.max_length
    ) {
      context.addIssue({ code: 'custom', message: 'Invalid string range.' })
    }
    if (
      field.minimum !== undefined &&
      field.maximum !== undefined &&
      field.minimum > field.maximum
    ) {
      context.addIssue({ code: 'custom', message: 'Invalid numeric range.' })
    }
  })

export const assetSpecificationDefinitionSchema = z
  .object({
    definition_schema_version: z.literal(1),
    asset_type_id: uuidSchema,
    revision: z.number().int().positive(),
    fields: z.array(assetSpecificationFieldSchema).max(200),
  })
  .strict()
  .superRefine((definition, context) => {
    const keys = definition.fields.map((field) => field.key)
    if (new Set(keys).size !== keys.length) {
      context.addIssue({
        code: 'custom',
        path: ['fields'],
        message: 'Specification field keys must be unique.',
      })
    }
  })

export const assetLookupSchema = z
  .object({
    id: uuidSchema,
    code: z.string().trim().min(1).max(64),
    name: z.string().trim().min(1).max(160),
    registration_status: assetRegistrationStatusSchema,
    operational_condition: assetOperationalConditionSchema,
  })
  .strict()

export const assetTypeLookupSchema = z
  .object({
    id: uuidSchema,
    name: z.string().trim().min(1).max(160),
  })
  .strict()

export type AssetPermissionCode = (typeof assetPermissionCodes)[number]
export type AssetRegistrationStatus = z.infer<typeof assetRegistrationStatusSchema>
export type AssetOperationalCondition = z.infer<typeof assetOperationalConditionSchema>
export type AssetSpecificationFieldType = z.infer<typeof assetSpecificationFieldTypeSchema>
export type AssetSpecificationDefinition = z.infer<typeof assetSpecificationDefinitionSchema>
export type AssetLookup = z.infer<typeof assetLookupSchema>
export type AssetTypeLookup = z.infer<typeof assetTypeLookupSchema>

export const assetTypeStatusSchema = z.enum(['ACTIVE', 'INACTIVE'])

const versionSchema = z.number().int().positive()
const timestampSchema = z.string().datetime({ offset: true })
const assetTypeNameSchema = z.string().trim().min(1).max(160)
const assetTypeDescriptionSchema = z.string().trim().max(2_000).nullable()
const commandReasonSchema = z.string().trim().min(1).max(500)
const idempotencyKeySchema = z
  .string()
  .min(8)
  .max(200)
  .regex(/^[A-Za-z0-9][A-Za-z0-9._:-]*$/)

export const assetSpecificationFieldsSchema = z
  .array(assetSpecificationFieldSchema)
  .max(200)
  .superRefine((fields, context) => {
    const keys = fields.map((field) => field.key)
    if (new Set(keys).size !== keys.length) {
      context.addIssue({
        code: 'custom',
        message: 'Specification field keys must be unique.',
      })
    }
  })

export const assetTypeCommandResultSchema = z
  .object({
    id: uuidSchema,
    version: versionSchema,
    status: assetTypeStatusSchema,
    current_revision: versionSchema,
    command_correlation_id: uuidSchema,
  })
  .strict()

export const assetTypeListItemSchema = z
  .object({
    id: uuidSchema,
    name: assetTypeNameSchema,
    description: assetTypeDescriptionSchema,
    status: assetTypeStatusSchema,
    current_revision: versionSchema,
    version: versionSchema,
    created_at: timestampSchema,
    updated_at: timestampSchema,
  })
  .strict()

export const assetTypeRevisionSchema = z
  .object({
    revision: versionSchema,
    definition_schema_version: z.literal(1),
    specification_definition: assetSpecificationDefinitionSchema,
    created_at: timestampSchema,
  })
  .strict()

export const assetTypeSchema = assetTypeListItemSchema
  .extend({
    specification_definition: assetSpecificationDefinitionSchema,
    revisions: z.array(assetTypeRevisionSchema).min(1),
  })
  .strict()
  .superRefine((assetType, context) => {
    if (
      assetType.specification_definition.asset_type_id !== assetType.id ||
      assetType.specification_definition.revision !== assetType.current_revision
    ) {
      context.addIssue({
        code: 'custom',
        message: 'Current specification definition must match the Asset Type revision.',
      })
    }
    const revisions = assetType.revisions.map((revision) => revision.revision)
    if (new Set(revisions).size !== revisions.length) {
      context.addIssue({
        code: 'custom',
        path: ['revisions'],
        message: 'Asset Type revisions must be unique.',
      })
    }
    if (
      revisions.some(
        (revision, index) => index > 0 && revision <= revisions[index - 1]!,
      )
    ) {
      context.addIssue({
        code: 'custom',
        path: ['revisions'],
        message: 'Asset Type revisions must be ordered by revision.',
      })
    }
    if (!revisions.includes(assetType.current_revision)) {
      context.addIssue({
        code: 'custom',
        path: ['revisions'],
        message: 'Asset Type revisions must include the current revision.',
      })
    }
  })

export const assetTypeCommandContextSchema = z
  .object({
    reason: commandReasonSchema,
    correlationId: uuidSchema,
    idempotencyKey: idempotencyKeySchema,
  })
  .strict()
const versionedAssetTypeCommandSchema = z.object({
  id: uuidSchema,
  expectedVersion: versionSchema,
  ...assetTypeCommandContextSchema.shape,
})

export const createAssetTypeInputSchema = z
  .object({
    name: assetTypeNameSchema,
    description: assetTypeDescriptionSchema,
    specificationFields: assetSpecificationFieldsSchema,
    ...assetTypeCommandContextSchema.shape,
  })
  .strict()
export const updateAssetTypeInputSchema = z
  .object({
    name: assetTypeNameSchema,
    description: assetTypeDescriptionSchema,
    specificationFields: assetSpecificationFieldsSchema.nullable(),
    ...versionedAssetTypeCommandSchema.shape,
  })
  .strict()
export const assetTypeStatusCommandInputSchema =
  versionedAssetTypeCommandSchema.strict()

export const assetTypeListInputSchema = z
  .object({
    searchText: z.string().trim().max(160).nullable().optional(),
    status: assetTypeStatusSchema.nullable().optional(),
    limit: z.number().int().min(1).max(100).optional(),
    offset: z.number().int().nonnegative().optional(),
  })
  .strict()
export const assetTypeLookupInputSchema = z
  .object({
    searchText: z.string().trim().max(160).nullable().optional(),
    limit: z.number().int().min(1).max(100).optional(),
  })
  .strict()
export const assetTypeIdSchema = uuidSchema

export type AssetTypeStatus = z.infer<typeof assetTypeStatusSchema>
export type AssetSpecificationFields = z.infer<
  typeof assetSpecificationFieldsSchema
>
export type AssetTypeCommandResult = z.infer<
  typeof assetTypeCommandResultSchema
>
export type AssetTypeListItem = z.infer<typeof assetTypeListItemSchema>
export type AssetTypeRevision = z.infer<typeof assetTypeRevisionSchema>
export type AssetType = z.infer<typeof assetTypeSchema>
export type CreateAssetTypeInput = z.infer<typeof createAssetTypeInputSchema>
export type UpdateAssetTypeInput = z.infer<typeof updateAssetTypeInputSchema>
export type AssetTypeStatusCommandInput = z.infer<
  typeof assetTypeStatusCommandInputSchema
>
export type AssetTypeListInput = z.infer<typeof assetTypeListInputSchema>
export type AssetTypeLookupInput = z.infer<typeof assetTypeLookupInputSchema>

export type AssetTypeQueryProjection = 'list' | 'get' | 'lookup'

export function assetTypeQueryKey(
  tenantId: string,
  projection: AssetTypeQueryProjection,
  filters: Readonly<Record<string, string | number | null>> = {},
): readonly unknown[] {
  return ['tenant', tenantId, 'asset-types', projection, filters] as const
}

// --- W5B.3 Asset identity/domain contracts ---

export const assetCodeSchema = z
  .string()
  .regex(/^AT-[0-9]{5,}$/)
  .max(64)
const assetNameSchema = z.string().trim().min(1).max(160)
const assetDescriptionSchema = z.string().trim().max(2_000).nullable()
export const assetAliasSchema = z
  .string()
  .trim()
  .min(1)
  .max(160)
  .refine((alias) => !/^at-[0-9]{5,}$/i.test(alias), {
    message: 'Alias cannot use the reserved canonical AT code namespace.',
  })
export const assetSpecificationsSchema = z.record(
  specificationKeySchema,
  z.union([z.string(), z.number().finite(), z.boolean(), z.null()]),
)

export const assetCommandResultSchema = z
  .object({
    id: uuidSchema,
    code: assetCodeSchema,
    version: versionSchema,
    registration_status: assetRegistrationStatusSchema,
    operational_condition: assetOperationalConditionSchema,
    asset_type_id: uuidSchema,
    asset_type_revision: versionSchema,
    command_correlation_id: uuidSchema,
  })
  .strict()

export const assetListItemSchema = z
  .object({
    id: uuidSchema,
    code: assetCodeSchema,
    name: assetNameSchema,
    description: assetDescriptionSchema,
    asset_type_id: uuidSchema,
    asset_type_revision: versionSchema,
    parent_asset_id: uuidSchema.nullable(),
    location_id: uuidSchema.nullable(),
    cost_center_id: uuidSchema.nullable(),
    registration_status: assetRegistrationStatusSchema,
    operational_condition: assetOperationalConditionSchema,
    version: versionSchema,
    created_at: timestampSchema,
    updated_at: timestampSchema,
  })
  .strict()

export const assetIdentifierSchema = z
  .object({
    id: uuidSchema,
    kind: z.enum(['CANONICAL', 'ALIAS', 'LEGACY_ALIAS']),
    identifier: z.string().trim().min(1).max(160),
    retired_at: timestampSchema.nullable(),
  })
  .strict()

export const assetSchema = assetListItemSchema
  .extend({
    specifications: assetSpecificationsSchema,
    specification_definition: assetSpecificationDefinitionSchema,
    identifiers: z.array(assetIdentifierSchema).min(1),
  })
  .strict()
  .superRefine((asset, context) => {
    if (
      asset.specification_definition.asset_type_id !== asset.asset_type_id ||
      asset.specification_definition.revision !== asset.asset_type_revision
    ) {
      context.addIssue({
        code: 'custom',
        message: 'Specification definition must match the bound Asset Type revision.',
      })
    }
    const canonical = asset.identifiers.filter(
      (identifier) => identifier.kind === 'CANONICAL',
    )
    if (
      canonical.length !== 1 ||
      canonical[0]?.identifier !== asset.code ||
      canonical[0]?.retired_at !== null
    ) {
      context.addIssue({
        code: 'custom',
        path: ['identifiers'],
        message: 'Asset must carry exactly one active canonical identifier equal to its code.',
      })
    }
  })

const assetCommandContextSchema = assetTypeCommandContextSchema
const aliasesToAddSchema = z
  .array(assetAliasSchema)
  .max(50)
  .superRefine((aliases, context) => {
    const normalized = aliases.map((alias) =>
      alias.trim().replace(/\s+/g, ' ').toLowerCase(),
    )
    if (new Set(normalized).size !== normalized.length) {
      context.addIssue({
        code: 'custom',
        message: 'Aliases must be unique after normalization.',
      })
    }
  })

export const createAssetInputSchema = z
  .object({
    name: assetNameSchema,
    description: assetDescriptionSchema,
    assetTypeId: uuidSchema,
    parentAssetId: uuidSchema.nullable(),
    locationId: uuidSchema.nullable(),
    costCenterId: uuidSchema.nullable(),
    operationalCondition: assetOperationalConditionSchema,
    specifications: assetSpecificationsSchema,
    aliases: aliasesToAddSchema,
    ...assetCommandContextSchema.shape,
  })
  .strict()
export const updateAssetInputSchema = z
  .object({
    id: uuidSchema,
    expectedVersion: versionSchema,
    name: assetNameSchema,
    description: assetDescriptionSchema,
    locationId: uuidSchema.nullable(),
    costCenterId: uuidSchema.nullable(),
    operationalCondition: assetOperationalConditionSchema,
    specifications: assetSpecificationsSchema,
    aliasesToAdd: aliasesToAddSchema,
    aliasesToRetire: z.array(uuidSchema).max(50),
    ...assetCommandContextSchema.shape,
  })
  .strict()
export const assetListInputSchema = z
  .object({
    searchText: z.string().trim().max(160).nullable().optional(),
    registrationStatus: assetRegistrationStatusSchema.nullable().optional(),
    assetTypeId: uuidSchema.nullable().optional(),
    limit: z.number().int().min(1).max(100).optional(),
    offset: z.number().int().nonnegative().optional(),
  })
  .strict()
export const assetLookupInputSchema = z
  .object({
    searchText: z.string().trim().max(160).nullable().optional(),
    limit: z.number().int().min(1).max(100).optional(),
  })
  .strict()
export const assetIdSchema = uuidSchema

export type AssetCommandResult = z.infer<typeof assetCommandResultSchema>
export type AssetListItem = z.infer<typeof assetListItemSchema>
export type AssetIdentifier = z.infer<typeof assetIdentifierSchema>
export type Asset = z.infer<typeof assetSchema>
export type CreateAssetInput = z.infer<typeof createAssetInputSchema>
export type UpdateAssetInput = z.infer<typeof updateAssetInputSchema>
export type AssetListInput = z.infer<typeof assetListInputSchema>
export type AssetLookupInput = z.infer<typeof assetLookupInputSchema>

export type AssetQueryProjection = 'list' | 'get' | 'lookup'

export function assetQueryKey(
  tenantId: string,
  projection: AssetQueryProjection,
  filters: Readonly<Record<string, string | number | null>> = {},
): readonly unknown[] {
  return ['tenant', tenantId, 'assets', projection, filters] as const
}
