import type { ZodType } from 'zod'
import type { AppSupabaseClient } from '@/infrastructure/supabase/client'
import { AppError, type AppErrorCategory } from '@/shared/errors/app-error'
import {
  assetTypeCommandResultSchema,
  assetTypeIdSchema,
  assetTypeListInputSchema,
  assetTypeListItemSchema,
  assetTypeLookupInputSchema,
  assetTypeLookupSchema,
  assetTypeSchema,
  assetTypeStatusCommandInputSchema,
  createAssetTypeInputSchema,
  updateAssetTypeInputSchema,
  type AssetType,
  type AssetTypeCommandResult,
  type AssetTypeListInput,
  type AssetTypeListItem,
  type AssetTypeLookup,
  type AssetTypeLookupInput,
  type AssetTypeStatusCommandInput,
  type CreateAssetTypeInput,
  type UpdateAssetTypeInput,
} from '@/shared/assets/assets'

type RpcRequest = PromiseLike<{ data: unknown; error: unknown }>

interface RpcErrorShape {
  readonly code?: unknown
  readonly message?: unknown
}

export interface AssetTypeGateway {
  createAssetType(input: CreateAssetTypeInput): Promise<AssetTypeCommandResult>
  updateAssetType(input: UpdateAssetTypeInput): Promise<AssetTypeCommandResult>
  inactivateAssetType(
    input: AssetTypeStatusCommandInput,
  ): Promise<AssetTypeCommandResult>
  reactivateAssetType(
    input: AssetTypeStatusCommandInput,
  ): Promise<AssetTypeCommandResult>
  listAssetTypes(
    input?: AssetTypeListInput,
  ): Promise<readonly AssetTypeListItem[]>
  getAssetType(id: string): Promise<AssetType | null>
  lookupAssetTypes(
    input?: AssetTypeLookupInput,
  ): Promise<readonly AssetTypeLookup[]>
}

function errorFromRpc(error: unknown): AppError {
  const source = error as RpcErrorShape | null
  const sqlState = typeof source?.code === 'string' ? source.code : undefined
  const message = typeof source?.message === 'string' ? source.message : undefined
  const code =
    message?.match(/\b[A-Z][A-Z0-9_]+\b/)?.[0] ??
    'ASSET_TYPE_BOUNDARY_UNAVAILABLE'
  let category: AppErrorCategory = 'unavailable'
  if (sqlState === '42501' || code === 'AUTHORIZATION_DENIED')
    category = 'forbidden'
  else if (
    code.includes('VERSION_CONFLICT') ||
    code.includes('STATE_OR_VERSION_CONFLICT') ||
    code.includes('IDEMPOTENCY_CONFLICT') ||
    sqlState === '23505'
  )
    category = 'conflict'
  else if (sqlState === '22023' || code.startsWith('INVALID_'))
    category = 'validation'
  return new AppError({
    code,
    category,
    userMessage: 'Não foi possível acessar os tipos de ativo com segurança.',
    cause: error,
  })
}

function invalidResponse(cause: unknown): AppError {
  return new AppError({
    code: 'ASSET_TYPE_BOUNDARY_INVALID_RESPONSE',
    category: 'unavailable',
    userMessage: 'A resposta de tipos de ativo é inválida.',
    cause,
  })
}

async function parseRpc<T>(request: RpcRequest, schema: ZodType<T>): Promise<T> {
  const { data, error } = await request
  if (error !== null) throw errorFromRpc(error)
  const parsed = schema.safeParse(data)
  if (!parsed.success) throw invalidResponse(parsed.error)
  return parsed.data
}
function command(request: RpcRequest): Promise<AssetTypeCommandResult> {
  return parseRpc(request, assetTypeCommandResultSchema)
}
function rows<T>(request: RpcRequest, schema: ZodType<T>): Promise<readonly T[]> {
  return parseRpc(request, schema.array())
}
async function detail<T>(
  request: RpcRequest,
  schema: ZodType<T>,
): Promise<T | null> {
  const result = await rows(request, schema)
  if (result.length > 1) throw invalidResponse('detail returned multiple rows')
  return result[0] ?? null
}
function sqlNullable<T>(value: T | null): T {
  return value as T
}
function contextArgs(input: {
  readonly reason: string
  readonly correlationId: string
  readonly idempotencyKey: string
}) {
  return {
    reason: input.reason,
    correlation_id: input.correlationId,
    idempotency_key: input.idempotencyKey,
  }
}
function versionedArgs(input: {
  readonly id: string
  readonly expectedVersion: number
  readonly reason: string
  readonly correlationId: string
  readonly idempotencyKey: string
}) {
  return { id: input.id, expected_version: input.expectedVersion, ...contextArgs(input) }
}

export function createAssetTypeGateway(
  client: AppSupabaseClient,
): AssetTypeGateway {
  return {
    createAssetType(raw) {
      const input = createAssetTypeInputSchema.parse(raw)
      return command(
        client.rpc('create_asset_type', {
          name: input.name,
          description: sqlNullable(input.description),
          specification_fields: input.specificationFields,
          ...contextArgs(input),
        }),
      )
    },
    updateAssetType(raw) {
      const input = updateAssetTypeInputSchema.parse(raw)
      return command(
        client.rpc('update_asset_type', {
          ...versionedArgs(input),
          name: input.name,
          description: sqlNullable(input.description),
          specification_fields: sqlNullable(input.specificationFields),
        }),
      )
    },
    inactivateAssetType(raw) {
      const input = assetTypeStatusCommandInputSchema.parse(raw)
      return command(client.rpc('inactivate_asset_type', versionedArgs(input)))
    },
    reactivateAssetType(raw) {
      const input = assetTypeStatusCommandInputSchema.parse(raw)
      return command(client.rpc('reactivate_asset_type', versionedArgs(input)))
    },
    listAssetTypes(raw = {}) {
      const input = assetTypeListInputSchema.parse(raw)
      return rows(
        client.rpc('list_asset_types', {
          search_text: sqlNullable(input.searchText ?? null),
          status_filter: sqlNullable(input.status ?? null),
          result_limit: input.limit ?? 50,
          result_offset: input.offset ?? 0,
        }),
        assetTypeListItemSchema,
      )
    },
    getAssetType(raw) {
      const id = assetTypeIdSchema.parse(raw)
      return detail(client.rpc('get_asset_type', { target_id: id }), assetTypeSchema)
    },
    lookupAssetTypes(raw = {}) {
      const input = assetTypeLookupInputSchema.parse(raw)
      return rows(
        client.rpc('lookup_asset_types', {
          search_text: sqlNullable(input.searchText ?? null),
          result_limit: input.limit ?? 20,
        }),
        assetTypeLookupSchema,
      )
    },
  }
}
