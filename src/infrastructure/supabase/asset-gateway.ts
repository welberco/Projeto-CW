import type { ZodType } from 'zod'
import type { AppSupabaseClient } from '@/infrastructure/supabase/client'
import { AppError, type AppErrorCategory } from '@/shared/errors/app-error'
import {
  assetCommandResultSchema,
  assetIdSchema,
  assetListInputSchema,
  assetListItemSchema,
  assetLookupInputSchema,
  assetLookupSchema,
  assetSchema,
  createAssetInputSchema,
  updateAssetInputSchema,
  type Asset,
  type AssetCommandResult,
  type AssetListInput,
  type AssetListItem,
  type AssetLookup,
  type AssetLookupInput,
  type CreateAssetInput,
  type UpdateAssetInput,
} from '@/shared/assets/assets'

type RpcRequest = PromiseLike<{ data: unknown; error: unknown }>

interface RpcErrorShape {
  readonly code?: unknown
  readonly message?: unknown
}

export interface AssetGateway {
  createAsset(input: CreateAssetInput): Promise<AssetCommandResult>
  updateAsset(input: UpdateAssetInput): Promise<AssetCommandResult>
  listAssets(input?: AssetListInput): Promise<readonly AssetListItem[]>
  getAsset(id: string): Promise<Asset | null>
  lookupAssets(input?: AssetLookupInput): Promise<readonly AssetLookup[]>
}

function errorFromRpc(error: unknown): AppError {
  const source = error as RpcErrorShape | null
  const sqlState = typeof source?.code === 'string' ? source.code : undefined
  const message = typeof source?.message === 'string' ? source.message : undefined
  const code =
    message?.match(/\b[A-Z][A-Z0-9_]+\b/)?.[0] ?? 'ASSET_BOUNDARY_UNAVAILABLE'
  let category: AppErrorCategory = 'unavailable'
  if (sqlState === '42501' || code === 'AUTHORIZATION_DENIED')
    category = 'forbidden'
  else if (
    code.includes('CONFLICT') ||
    code.endsWith('_UNAVAILABLE') ||
    code === 'ASSET_PARENT_NOT_ACTIVE' ||
    sqlState === '23505'
  )
    category = 'conflict'
  else if (sqlState === '22023' || code.startsWith('INVALID_'))
    category = 'validation'
  return new AppError({
    code,
    category,
    userMessage: 'Não foi possível acessar os ativos com segurança.',
    cause: error,
  })
}

function invalidResponse(cause: unknown): AppError {
  return new AppError({
    code: 'ASSET_BOUNDARY_INVALID_RESPONSE',
    category: 'unavailable',
    userMessage: 'A resposta de ativos é inválida.',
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
function command(request: RpcRequest): Promise<AssetCommandResult> {
  return parseRpc(request, assetCommandResultSchema)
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

export function createAssetGateway(client: AppSupabaseClient): AssetGateway {
  return {
    createAsset(raw) {
      const input = createAssetInputSchema.parse(raw)
      return command(
        client.rpc('create_asset', {
          name: input.name,
          description: sqlNullable(input.description),
          asset_type_id: input.assetTypeId,
          parent_asset_id: sqlNullable(input.parentAssetId),
          location_id: sqlNullable(input.locationId),
          cost_center_id: sqlNullable(input.costCenterId),
          operational_condition: input.operationalCondition,
          specifications: input.specifications,
          aliases: input.aliases,
          ...contextArgs(input),
        }),
      )
    },
    updateAsset(raw) {
      const input = updateAssetInputSchema.parse(raw)
      return command(
        client.rpc('update_asset', {
          id: input.id,
          expected_version: input.expectedVersion,
          name: input.name,
          description: sqlNullable(input.description),
          location_id: sqlNullable(input.locationId),
          cost_center_id: sqlNullable(input.costCenterId),
          operational_condition: input.operationalCondition,
          specifications: input.specifications,
          aliases_to_add: input.aliasesToAdd,
          aliases_to_retire: input.aliasesToRetire,
          ...contextArgs(input),
        }),
      )
    },
    listAssets(raw = {}) {
      const input = assetListInputSchema.parse(raw)
      return rows(
        client.rpc('list_assets', {
          search_text: sqlNullable(input.searchText ?? null),
          registration_status_filter: sqlNullable(
            input.registrationStatus ?? null,
          ),
          asset_type_id_filter: sqlNullable(input.assetTypeId ?? null),
          result_limit: input.limit ?? 50,
          result_offset: input.offset ?? 0,
        }),
        assetListItemSchema,
      )
    },
    getAsset(raw) {
      const id = assetIdSchema.parse(raw)
      return detail(client.rpc('get_asset', { target_id: id }), assetSchema)
    },
    lookupAssets(raw = {}) {
      const input = assetLookupInputSchema.parse(raw)
      return rows(
        client.rpc('lookup_assets', {
          search_text: sqlNullable(input.searchText ?? null),
          result_limit: input.limit ?? 20,
        }),
        assetLookupSchema,
      )
    },
  }
}
