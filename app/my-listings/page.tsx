import {redirect} from 'next/navigation';
import Header from '@/components/header';
import {createClient} from '@/lib/supabase/server';
import {takeDownListing,restoreListing} from '@/app/actions';

export const dynamic='force-dynamic';
export default async function MyListings({searchParams}:{searchParams:Promise<{removed?:string;restored?:string;error?:string}>}) {
  const s=await createClient();
  const {data:{user}}=await s.auth.getUser();
  if(!user) redirect('/login');
  const {data:profile}=await s.from('profiles').select('status').eq('id',user.id).single();
  if(profile?.status!=='approved') redirect('/account');
  const [{data:listings},{removed,restored,error}]=await Promise.all([
    s.from('listings').select('*').eq('owner_id',user.id).order('created_at',{ascending:false}),
    searchParams
  ]);
  return <><Header/><main className="wrap page">
    <div className="eyebrow">Your marketplace posts</div>
    <h1 style={{fontFamily:'Cinzel'}}>Manage my listings</h1>
    <p className="muted">Take down requests you no longer need, or restore a cancelled request later.</p>
    {removed&&<div className="notice">Your listing has been taken down from the Marketplace.</div>}
    {restored&&<div className="notice">Your listing is live on the Marketplace again.</div>}
    {error&&<div className="notice">That listing could not be updated. It may already have an accepted trade or may no longer be available to change.</div>}
    <div className="panel">
      {listings?.length?listings.map((l:any)=><div className="row" key={l.id}>
        <div style={{minWidth:0,flex:1}}>
          <strong>{l.offering_quantity} {l.offering_item} ⇄ {l.wanted_quantity} {l.wanted_item}</strong>
          <div className="muted small">Posted {new Date(l.created_at).toLocaleString()}</div>
          {l.notes&&<div className="muted small">{l.notes}</div>}
          <span className="pill goldpill">{l.status}</span>
        </div>
        <div className="actions">
          {l.status==='open'&&<form action={takeDownListing}>
            <input type="hidden" name="listing_id" value={l.id}/>
            <button className="btn danger" type="submit">Take down</button>
          </form>}
          {l.status==='cancelled'&&<form action={restoreListing}>
            <input type="hidden" name="listing_id" value={l.id}/>
            <button className="btn primary" type="submit">Restore listing</button>
          </form>}
          {l.status==='agreed'&&<span className="muted small">Trade agreed — listing locked</span>}
          {l.status==='completed'&&<span className="muted small">Trade completed</span>}
        </div>
      </div>):<div className="empty">You haven't created any listings yet. <a href="/listings/new">Create your first request.</a></div>}
    </div>
  </main></>;
}
