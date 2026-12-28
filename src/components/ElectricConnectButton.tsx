import React, { useEffect, useState } from 'react';
import { Power, ShieldCheck, ShieldOff } from 'lucide-react';

interface ElectricConnectButtonProps {
  isConnected: boolean;
  isConnecting: boolean;
  isSuspended?: boolean;
  onClick: () => void;
  isBlue: boolean;
  modeLabel?: string;
}

/**
 * Bouton de connexion VPN style Play Store Pro (NPV Tunnel / Proton / NordVPN) :
 * - Palette sobre et professionnelle : Bleu Cobalt (#2563EB) au repos,
 *   Émeraude (#10B981) protégé, Rouge (#EF4444) suspendu.
 * - Anneaux de précision fluides (compositor-only: transform & opacity).
 */
export const ElectricConnectButton: React.FC<ElectricConnectButtonProps> = ({
  isConnected,
  isConnecting,
  isSuspended = false,
  onClick,
  isBlue,
  modeLabel = '',
}) => {
  const [burstKey, setBurstKey] = useState(0);
  const [prevConnected, setPrevConnected] = useState(isConnected);

  useEffect(() => {
    if (isConnected && !prevConnected) {
      setBurstKey((k) => k + 1);
    }
    setPrevConnected(isConnected);
  }, [isConnected, prevConnected]);

  const primaryStroke = isSuspended
    ? '#EF4444'
    : isConnected
    ? '#10B981'
    : '#2563EB';

  const secondaryStroke = isSuspended
    ? '#F87171'
    : isConnected
    ? '#34D399'
    : '#38BDF8';

  return (
    <div className="flex flex-col items-center justify-center w-full py-1">
      <button
        type="button"
        onClick={onClick}
        aria-label={
          isSuspended
            ? 'Accès VPN suspendu'
            : isConnected
            ? 'Déconnecter le VPN Orange'
            : isConnecting
            ? 'Connexion VPN en cours'
            : 'Connecter le VPN Orange'
        }
        className="group relative flex items-center justify-center w-[178px] h-[178px] sm:w-[194px] sm:h-[194px] rounded-full cursor-pointer select-none focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-blue-500/70 focus-visible:ring-offset-4 dark:focus-visible:ring-offset-[#0B1120] transition-transform duration-200 active:scale-[0.95]"
      >
        {/* Halo ambiant discret */}
        <div
          aria-hidden="true"
          className={`absolute inset-0 rounded-full pointer-events-none transition-all duration-500 ${
            isConnected
              ? 'opacity-100 scale-110 animate-electric-corona'
              : isConnecting
              ? 'opacity-90 scale-105'
              : 'opacity-45 group-hover:opacity-75'
          }`}
          style={{
            background: isSuspended
              ? 'radial-gradient(circle, rgba(239,68,68,0.26) 0%, rgba(239,68,68,0.06) 48%, transparent 72%)'
              : isConnected
              ? 'radial-gradient(circle, rgba(16,185,129,0.34) 0%, rgba(16,185,129,0.08) 48%, transparent 74%)'
              : isConnecting
              ? 'radial-gradient(circle, rgba(37,99,235,0.32) 0%, rgba(56,189,248,0.10) 48%, transparent 74%)'
              : isBlue
              ? 'radial-gradient(circle, rgba(37,99,235,0.22) 0%, rgba(37,99,235,0.05) 50%, transparent 74%)'
              : 'radial-gradient(circle, rgba(37,99,235,0.14) 0%, rgba(37,99,235,0.03) 50%, transparent 74%)',
          }}
        />

        {/* Ondes d'expansion en état protégé */}
        {isConnected && (
          <>
            <span
              aria-hidden="true"
              className="absolute inset-2 rounded-full border border-emerald-400/55 pointer-events-none animate-electric-wave"
            />
            <span
              aria-hidden="true"
              className="absolute inset-2 rounded-full border border-emerald-500/35 pointer-events-none animate-electric-wave-delay"
            />
          </>
        )}

        {/* Onde de choc instantanée à la connexion */}
        {isConnected && burstKey > 0 && (
          <span
            key={burstKey}
            aria-hidden="true"
            className="absolute inset-0 rounded-full border-2 border-emerald-300/80 pointer-events-none animate-transform-burst"
          />
        )}

        {/* Anneau extérieur de précision */}
        <svg
          viewBox="0 0 220 220"
          className={`absolute inset-0 w-full h-full pointer-events-none ${
            isConnecting
              ? 'animate-electric-spin-fast'
              : isConnected
              ? 'animate-electric-spin'
              : ''
          }`}
          aria-hidden="true"
        >
          <defs>
            <linearGradient id="vortexArcMain" x1="0%" y1="0%" x2="100%" y2="100%">
              <stop offset="0%" stopColor={primaryStroke} stopOpacity="1" />
              <stop offset="60%" stopColor={secondaryStroke} stopOpacity="0.88" />
              <stop offset="100%" stopColor={primaryStroke} stopOpacity="0.12" />
            </linearGradient>
            <linearGradient id="vortexArcSub" x1="100%" y1="0%" x2="0%" y2="100%">
              <stop offset="0%" stopColor={secondaryStroke} stopOpacity="0.85" />
              <stop offset="100%" stopColor={primaryStroke} stopOpacity="0.08" />
            </linearGradient>
          </defs>

          <circle
            cx="110"
            cy="110"
            r="99"
            fill="none"
            stroke={isBlue ? 'rgba(148,163,184,0.16)' : 'rgba(15,23,42,0.09)'}
            strokeWidth="1.4"
          />

          <circle
            cx="110"
            cy="110"
            r="99"
            fill="none"
            stroke="url(#vortexArcMain)"
            strokeWidth={isConnected || isConnecting ? '3.4' : '2.4'}
            strokeLinecap="round"
            strokeDasharray="155 160 110 190"
            opacity={isConnected || isConnecting ? 1 : 0.72}
          />

          {Array.from({ length: 24 }).map((_, i) => {
            const angle = (i * 15 * Math.PI) / 180;
            const r1 = i % 3 === 0 ? 89 : 92;
            const r2 = 95;
            const x1 = 110 + r1 * Math.cos(angle);
            const y1 = 110 + r1 * Math.sin(angle);
            const x2 = 110 + r2 * Math.cos(angle);
            const y2 = 110 + r2 * Math.sin(angle);
            return (
              <line
                key={i}
                x1={x1}
                y1={y1}
                x2={x2}
                y2={y2}
                stroke={
                  isConnected
                    ? 'rgba(16,185,129,0.52)'
                    : isBlue
                    ? 'rgba(148,163,184,0.28)'
                    : 'rgba(37,99,235,0.22)'
                }
                strokeWidth={i % 3 === 0 ? '1.6' : '1'}
                strokeLinecap="round"
              />
            );
          })}
        </svg>

        {/* Anneau interne contre-rotatif */}
        <svg
          viewBox="0 0 220 220"
          className={`absolute inset-0 w-full h-full pointer-events-none ${
            isConnected || isConnecting ? 'animate-electric-spin-reverse' : ''
          }`}
          aria-hidden="true"
        >
          <circle
            cx="110"
            cy="110"
            r="80"
            fill="none"
            stroke="url(#vortexArcSub)"
            strokeWidth={isConnected ? '2.4' : '1.6'}
            strokeLinecap="round"
            strokeDasharray="90 78 58 92"
            opacity={isConnected ? 0.9 : isConnecting ? 0.85 : 0.35}
          />
        </svg>

        {/* Cœur tactile du bouton */}
        <div
          className={`relative z-10 flex flex-col items-center justify-center w-[122px] h-[122px] sm:w-[132px] sm:h-[132px] rounded-full border transition-all duration-300 ${
            isSuspended
              ? 'bg-gradient-to-b from-red-500 to-red-700 border-red-300/60 text-white shadow-[0_14px_30px_rgba(239,68,68,0.35)]'
              : isConnected
              ? 'bg-gradient-to-b from-emerald-500 to-emerald-700 border-emerald-200/50 text-white shadow-[0_16px_36px_rgba(16,185,129,0.40),inset_0_2px_6px_rgba(255,255,255,0.28)]'
              : isConnecting
              ? 'bg-gradient-to-b from-blue-500 to-blue-700 border-blue-200/50 text-white shadow-[0_14px_32px_rgba(37,99,235,0.38),inset_0_2px_6px_rgba(255,255,255,0.25)]'
              : isBlue
              ? 'bg-gradient-to-b from-[#1A2844] to-[#0F172A] border-blue-500/35 text-white shadow-[0_16px_34px_rgba(2,6,23,0.65),inset_0_1px_1px_rgba(255,255,255,0.12)] group-hover:border-blue-400/65 group-hover:from-[#1E3156]'
              : 'bg-gradient-to-b from-white to-slate-50 border-slate-200 text-slate-900 shadow-[0_12px_28px_rgba(15,23,42,0.10),inset_0_2px_4px_rgba(255,255,255,0.95)] group-hover:border-blue-400/70 group-hover:shadow-[0_14px_32px_rgba(37,99,235,0.16)]'
          }`}
        >
          <span
            aria-hidden="true"
            className={`absolute inset-2 rounded-full border pointer-events-none ${
              isConnected || isConnecting || isSuspended
                ? 'border-white/20'
                : isBlue
                ? 'border-slate-500/20'
                : 'border-slate-200/80'
            }`}
          />

          <div className="relative flex items-center justify-center mb-1.5 transition-transform duration-200 group-hover:scale-105">
            {isSuspended ? (
              <ShieldOff size={34} strokeWidth={2.2} />
            ) : isConnected ? (
              <ShieldCheck size={36} strokeWidth={2.2} />
            ) : (
              <Power
                size={34}
                strokeWidth={2.3}
                className={
                  isConnecting
                    ? 'text-white'
                    : isBlue
                    ? 'text-blue-400'
                    : 'text-blue-600'
                }
              />
            )}
          </div>

          <span
            className={`text-[10.5px] font-bold tracking-[0.10em] uppercase ${
              isConnected || isConnecting || isSuspended
                ? 'text-white'
                : isBlue
                ? 'text-slate-100'
                : 'text-slate-800'
            }`}
          >
            {isSuspended
              ? 'Suspendu'
              : isConnected
              ? 'Protégé'
              : isConnecting
              ? 'Connexion'
              : 'Connecter'}
          </span>

          {modeLabel && (
            <span
              className={`mt-0.5 text-[8.5px] font-mono font-semibold ${
                isConnected || isConnecting || isSuspended
                  ? 'text-white/80'
                  : isBlue
                  ? 'text-blue-300/80'
                  : 'text-blue-600'
              }`}
            >
              {modeLabel}
            </span>
          )}
        </div>
      </button>
    </div>
  );
};
